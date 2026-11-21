import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../../core/epub_parser.dart';
import '../../core/models.dart';
import '../../core/navigation.dart';
import 'library_repository.dart';

Future<Uint8List> _extractArchivePageBytes(String path, String name) async {
  final input = InputFileStream(path);
  try {
    final archive = ZipDecoder().decodeStream(input);
    final entry = archive.findFile(name);
    if (entry == null || entry.size > 100 * 1024 * 1024) {
      throw StateError('압축 페이지 크기 제한 초과');
    }
    final bytes = Uint8List.fromList(entry.content);
    if (bytes.length > 100 * 1024 * 1024) {
      throw StateError('압축 페이지 크기 제한 초과');
    }
    return bytes;
  } finally {
    await input.close();
  }
}

class LocalLibraryRepository implements LibraryRepository {
  final Database db;
  LocalLibraryRepository(this.db);
  static const _createScanCacheSql =
      'CREATE TABLE IF NOT EXISTS scan_cache(path TEXT PRIMARY KEY, kind TEXT NOT NULL, size INTEGER NOT NULL, mtime TEXT NOT NULL, source_sig TEXT NOT NULL, source TEXT NOT NULL, id TEXT NOT NULL, pages TEXT NOT NULL)';
  static Future<LocalLibraryRepository> open(String path,{DatabaseFactory? factory})async {
    final db=await (factory??databaseFactory).openDatabase(path,options:OpenDatabaseOptions(version:1,onCreate:(db,_)async{
      await db.execute('CREATE TABLE books(id TEXT PRIMARY KEY, value TEXT NOT NULL, path TEXT NOT NULL, pages TEXT NOT NULL, source TEXT NOT NULL)');
      await db.execute('CREATE TABLE progress(id TEXT PRIMARY KEY, position TEXT NOT NULL, fraction REAL NOT NULL, updated INTEGER NOT NULL)');
      await db.execute('CREATE TABLE kv(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
      await db.execute('CREATE TABLE covers(id TEXT PRIMARY KEY, bytes BLOB NOT NULL)');
      await db.execute(_createScanCacheSql);
    }));
    await db.execute(_createScanCacheSql);
    return LocalLibraryRepository(db);
  }
  Future<dynamic> getValue(String key)async{final rows=await db.query('kv',where:'key=?',whereArgs:[key]);return rows.isEmpty?null:jsonDecode(rows.first['value'] as String);}
  Future<void> setValue(String key,dynamic value)async{await db.insert('kv',{'key':key,'value':jsonEncode(value)},conflictAlgorithm:ConflictAlgorithm.replace);}
  Future<List<LocalFolderSource>> sources()async=>((await getValue('sources')??[]) as List).map((s)=>LocalFolderSource.fromJson(s)).toList();
  Future<void> addSource(LocalFolderSource source)async{final all=await sources();final index=all.indexWhere((s)=>s.id==source.id);if(index<0){all.add(source);}else{all[index]=source;}await setValue('sources',all.map((s)=>s.toJson()).toList());}
  Future<void> removeSource(String id)async {
    await setValue('sources',(await sources()).where((s)=>s.id!=id).map((s)=>s.toJson()).toList());
    await db.transaction((tx)async{
      final rows=await tx.query('books',columns:['id'],where:'source=?',whereArgs:[id]);
      for(final row in rows){await tx.delete('covers',where:'id=?',whereArgs:[row['id']]);}
      await tx.delete('books',where:'source=?',whereArgs:[id]);
      await tx.delete('scan_cache',where:'source=?',whereArgs:[id]);
    });
  }
  @override Future<List<Book>> books()async {
    final progress={for(final row in await db.query('progress'))row['id']:row};
    final out=<Book>[];
    for(final row in await db.query('books')){
      final j=Map<String,dynamic>.from(jsonDecode(row['value'] as String));
      if(j['available']==false)continue;
      final pr=progress[row['id']];
      if(pr!=null){j.addAll({'fraction':pr['fraction'],'updated':pr['updated'],'finished':(pr['fraction'] as num)>=1});}
      out.add(Book.fromJson(j));
    }
    out.sort((a,b)=>compareKoreanNatural(a.title,b.title));
    return out;
  }
  Future<Map<String,Object?>> _row(String id)async{final r=await db.query('books',where:'id=?',whereArgs:[id]);if(r.isEmpty)throw StateError('책을 찾을 수 없습니다');return r.first;}
  @override Future<BookManifest> manifest(String id)async {
    final r=await _row(id);final pr=await db.query('progress',where:'id=?',whereArgs:[id]);
    return BookManifest(id:id,kind:jsonDecode(r['value'] as String)['kind'],pages:(jsonDecode(r['pages'] as String) as List).map((j)=>PageItem.fromJson(j)).toList(),position:pr.isEmpty?{}:jsonDecode(pr.first['position'] as String));
  }
  Future<Uint8List> _readArchivePage(String path, String name) =>
      Isolate.run(() => _extractArchivePageBytes(path, name));
  @override Future<Uint8List> page(String id,int index)async {
    final row=await _row(id);
    final kind=jsonDecode(row['value'] as String)['kind'] as String;
    final pages=(jsonDecode(row['pages'] as String) as List);
    final pageMap=pages[index] as Map;
    final name=pageMap['name'] as String;
    final path=row['path'] as String;
    if(kind=='epub'){
      final zipPath=pageMap['zip'] as String;
      if(pageMap['kind']=='image')return _readArchivePage(path,zipPath);
      final seg=(pageMap['seg'] as num?)?.toInt()??0;
      return Isolate.run(()=>extractEpubTextSegment(path,zipPath,seg));
    }
    if(kind=='archive')return _readArchivePage(path,name);
    return File(kind=='folder'?p.join(path,name):path).readAsBytes();
  }
  Future<Uint8List?> cover(String id)async{final rows=await db.query('covers',where:'id=?',whereArgs:[id]);return rows.isEmpty?null:rows.first['bytes'] as Uint8List;}
  @override Future<void> saveProgress(String id,Map<String,dynamic> position,double fraction)async{await db.insert('progress',{'id':id,'position':jsonEncode(position),'fraction':fraction.clamp(0,1),'updated':DateTime.now().millisecondsSinceEpoch},conflictAlgorithm:ConflictAlgorithm.replace);}
  @override Future<void> resetProgress(List<String> ids)async{await db.transaction((tx)async{for(final id in ids){await tx.delete('progress',where:'id=?',whereArgs:[id]);}});}
  Future<String> backupProgress()async=>jsonEncode({'version':1,'progress':await db.query('progress')});
  Future<void> restoreProgress(String backup)async {
    final j=jsonDecode(backup);if(j['version']!=1)throw const FormatException('지원하지 않는 백업');
    await db.transaction((tx)async{for(final row in j['progress']){await tx.insert('progress',Map<String,Object?>.from(row),conflictAlgorithm:ConflictAlgorithm.replace);}});
  }
  @override Future<ReaderSettings> settings()async=>ReaderSettings.fromJson(Map<String,dynamic>.from(await getValue('settings')??{}));
  @override Future<void> saveSettings(ReaderSettings value)=>setValue('settings',value.toJson());
  static bool image(String path)=>['.jpg','.jpeg','.png','.webp','.gif','.bmp'].contains(p.extension(path).toLowerCase());
  static bool readable(String path)=>image(path)||p.extension(path).toLowerCase()=='.txt';
  static String? _firstImageName(List<PageItem> pages){for(final page in pages){if(page.kind=='image')return page.name;}return null;}
  static String? _firstEpubImageZip(List<dynamic> rawPages){for(final item in rawPages){if(item is Map&&item['kind']=='image'&&item['zip'] is String)return item['zip'] as String;}return null;}
  @override Future<void> scan({Set<String> disconnectedSourceIds=const {}})async {
    await db.execute(_createScanCacheSql);
    final errors=<String>[];
    final allFoundIds=<String>{};
    final reachableSourceIds=<String>{};
    final failedPaths=<String>{};
    final existingBooks=<String,({String path,String source,bool available})>{};
    for(final row in await db.query('books',columns:['id','value','path','source'])){
      final j=jsonDecode(row['value'] as String) as Map<String,dynamic>;
      existingBooks[row['id'] as String]=(path:row['path'] as String,source:row['source'] as String,available:(j['available'] as bool?)??true);
    }
    final existingCovers=(await db.query('covers',columns:['id'])).map((r)=>r['id'] as String).toSet();
    final scanCache=<String,Map<String,Object?>>{};
    for(final row in await db.query('scan_cache')){
      if(existingBooks.containsKey(row['id']))scanCache[row['path'] as String]=row;
    }
    final pendingBooks=<Map<String,Object?>>[];
    final pendingCovers=<Map<String,Object?>>[];
    final pendingCache=<Map<String,Object?>>[];
    final pendingCoverIds=<String>{};
    final seenCachePaths=<String>{};
    for(final source in await sources()) {
      if(disconnectedSourceIds.contains(source.id))continue;
      final sourceSig='${source.id}:${source.name}';
      try {
        if(!await Directory(source.path).exists())throw const FileSystemException('폴더 접근 권한을 확인하세요');
        Future<void> recordBook({required String path,required String kind,required String id,required String pagesJson,required String? firstImage,required List<String> folder,required int size,required String? mtime,required bool cacheHit,required Future<Uint8List> Function() loadCover})async{
          allFoundIds.add(id);
          if(mtime!=null)seenCachePaths.add(path);
          final existing=existingBooks[id];
          final bookMatches=existing!=null&&existing.available&&existing.path==path&&existing.source==source.id;
          if(!cacheHit||!bookMatches){
            final root=kind=='folder'&&p.relative(path,from:source.path)=='.';
            final book=Book(id:id,title:root?source.name:p.basenameWithoutExtension(path),kind:kind,folder:root?[]:[source.name,...folder]);
            pendingBooks.add({'id':id,'value':jsonEncode(book.toJson()),'path':path,'pages':pagesJson,'source':source.id});
            existingBooks[id]=(path:path,source:source.id,available:true);
          }
          if(firstImage!=null&&!existingCovers.contains(id)&&!pendingCoverIds.contains(id)){
            pendingCovers.add({'id':id,'bytes':await loadCover()});
            pendingCoverIds.add(id);
            existingCovers.add(id);
          }
          if(!cacheHit&&mtime!=null){
            pendingCache.add({'path':path,'kind':kind,'size':size,'mtime':mtime,'source_sig':sourceSig,'source':source.id,'id':id,'pages':pagesJson});
          }
        }
        Future<void> walk(Directory dir)async {
          final entries=await dir.list(followLinks:false).toList();entries.sort((a,b)=>compareKoreanNatural(a.path,b.path));
          final rel=p.relative(dir.path,from:source.path);final folder=rel=='.'?<String>[]:p.split(rel);
          final imgs=entries.whereType<File>().where((f)=>image(f.path)).toList();
          if(imgs.isNotEmpty){
            final readableFiles=entries.whereType<File>().where((f)=>readable(f.path)).toList();
            final stats=await Future.wait(readableFiles.map((f)=>f.stat()));
            final sigBuf=StringBuffer();
            var validStats=true;
            for(var i=0;i<readableFiles.length;i++){
              final st=stats[i];
              if(st.type==FileSystemEntityType.notFound){validStats=false;break;}
              sigBuf..write(p.basename(readableFiles[i].path))..write('\x00')..write(st.size)..write('\x00')..write(st.modified.microsecondsSinceEpoch)..write('\n');
            }
            final folderSig=validStats?sha256.convert(utf8.encode(sigBuf.toString())).toString():null;
            final cached=folderSig!=null?scanCache[dir.path]:null;
            final folderList=folder.isEmpty?<String>[]:folder.sublist(0,folder.length-1);
            if(cached!=null&&cached['kind']=='folder'&&cached['size']==readableFiles.length&&cached['mtime']==folderSig&&cached['source_sig']==sourceSig){
              final id=cached['id'] as String;
              final pagesJson=cached['pages'] as String;
              final cachedPages=(jsonDecode(pagesJson) as List).map((x)=>PageItem.fromJson(x)).toList();
              final firstImage=_firstImageName(cachedPages);
              await recordBook(path:dir.path,kind:'folder',id:id,pagesJson:pagesJson,firstImage:firstImage,folder:folderList,size:readableFiles.length,mtime:folderSig,cacheHit:true,loadCover:()=>File(p.join(dir.path,firstImage!)).readAsBytes());
            }else{
              final pages=readableFiles.map((f)=>PageItem(p.basename(f.path),image(f.path)?'image':'text')).toList();
              if(pages.isNotEmpty){
                final id=sha256.convert(utf8.encode('${source.id}/${p.relative(dir.path,from:source.path)}')).toString();
                final firstImage=_firstImageName(pages);
                await recordBook(path:dir.path,kind:'folder',id:id,pagesJson:jsonEncode(pages.map((x)=>x.toJson()).toList()),firstImage:firstImage,folder:folderList,size:readableFiles.length,mtime:folderSig,cacheHit:false,loadCover:()=>File(p.join(dir.path,firstImage!)).readAsBytes());
              }
            }
          }
          for(final entry in entries){
            if(entry is Directory){await walk(entry);continue;}
            if(entry is! File)continue;
            final ext=p.extension(entry.path).toLowerCase();
            try{
              if(ext=='.cbz'||ext=='.zip'){
                final st=await entry.stat();
                final mtime=st.type==FileSystemEntityType.file?st.modified.microsecondsSinceEpoch.toString():null;
                final cached=mtime!=null?scanCache[entry.path]:null;
                if(cached!=null&&cached['kind']=='archive'&&cached['size']==st.size&&cached['mtime']==mtime&&cached['source_sig']==sourceSig){
                  final id=cached['id'] as String;
                  final pagesJson=cached['pages'] as String;
                  final cachedPages=(jsonDecode(pagesJson) as List).map((x)=>PageItem.fromJson(x)).toList();
                  final firstImage=_firstImageName(cachedPages);
                  await recordBook(path:entry.path,kind:'archive',id:id,pagesJson:pagesJson,firstImage:firstImage,folder:folder,size:st.size,mtime:mtime,cacheHit:true,loadCover:()=>_readArchivePage(entry.path,firstImage!));
                  continue;
                }
                final input=InputFileStream(entry.path);
                try{
                  final zip=ZipDecoder().decodeStream(input);
                  if(zip.length>50000)throw StateError('압축 항목 수 제한 초과');
                  final pages=zip.files.where((f)=>f.isFile&&readable(f.name)&&f.size<=100*1024*1024).map((f)=>PageItem(f.name,image(f.name)?'image':'text')).toList()..sort((a,b)=>compareKoreanNatural(a.name,b.name));
                  if(pages.isEmpty)continue;
                  final id=(await sha256.bind(entry.openRead()).first).toString();
                  final firstImage=_firstImageName(pages);
                  await recordBook(path:entry.path,kind:'archive',id:id,pagesJson:jsonEncode(pages.map((x)=>x.toJson()).toList()),firstImage:firstImage,folder:folder,size:st.size,mtime:mtime,cacheHit:false,loadCover:()async{
                    final coverEntry=zip.findFile(firstImage!);
                    if(coverEntry==null||coverEntry.size>100*1024*1024)throw StateError('압축 페이지 크기 제한 초과');
                    final bytes=Uint8List.fromList(coverEntry.content);
                    if(bytes.length>100*1024*1024)throw StateError('압축 페이지 크기 제한 초과');
                    return bytes;
                  });
                }finally{
                  await input.close();
                }
              }else if(ext=='.epub'){
                final st=await entry.stat();
                final mtime=st.type==FileSystemEntityType.file?st.modified.microsecondsSinceEpoch.toString():null;
                final cached=mtime!=null?scanCache[entry.path]:null;
                if(cached!=null&&cached['kind']=='epub'&&cached['size']==st.size&&cached['mtime']==mtime&&cached['source_sig']==sourceSig){
                  final id=cached['id'] as String;
                  final pagesJson=cached['pages'] as String;
                  final rawPages=jsonDecode(pagesJson) as List;
                  final firstImage=_firstEpubImageZip(rawPages);
                  await recordBook(path:entry.path,kind:'epub',id:id,pagesJson:pagesJson,firstImage:firstImage,folder:folder,size:st.size,mtime:mtime,cacheHit:true,loadCover:()=>_readArchivePage(entry.path,firstImage!));
                  continue;
                }
                final input=InputFileStream(entry.path);
                try{
                  final zip=ZipDecoder().decodeStream(input);
                  final epubPages=parseEpubArchive(zip);
                  final id=(await sha256.bind(entry.openRead()).first).toString();
                  String? firstImage;
                  for(final page in epubPages){if(page.kind=='image'){firstImage=page.zipPath;break;}}
                  await recordBook(path:entry.path,kind:'epub',id:id,pagesJson:jsonEncode(epubPages.map((x)=>x.toJson()).toList()),firstImage:firstImage,folder:folder,size:st.size,mtime:mtime,cacheHit:false,loadCover:()async{
                    final coverEntry=zip.findFile(firstImage!);
                    if(coverEntry==null||coverEntry.size>maxEpubItemBytes)throw StateError('EPUB 표지 크기 제한 초과');
                    final bytes=Uint8List.fromList(coverEntry.content);
                    if(bytes.length>maxEpubItemBytes)throw StateError('EPUB 표지 크기 제한 초과');
                    return bytes;
                  });
                }finally{
                  await input.close();
                }
              }else if(ext=='.pdf'||(ext=='.txt'&&imgs.isEmpty)){
                final kind=ext=='.pdf'?'pdf':'txt';
                final st=await entry.stat();
                final mtime=st.type==FileSystemEntityType.file?st.modified.microsecondsSinceEpoch.toString():null;
                final cached=mtime!=null?scanCache[entry.path]:null;
                if(cached!=null&&cached['kind']==kind&&cached['size']==st.size&&cached['mtime']==mtime&&cached['source_sig']==sourceSig){
                  final id=cached['id'] as String;
                  final pagesJson=cached['pages'] as String;
                  await recordBook(path:entry.path,kind:kind,id:id,pagesJson:pagesJson,firstImage:null,folder:folder,size:st.size,mtime:mtime,cacheHit:true,loadCover:()async=>Uint8List(0));
                  continue;
                }
                final pages=[PageItem(p.basename(entry.path),kind=='pdf'?'pdf':'text')];
                final id=(await sha256.bind(entry.openRead()).first).toString();
                await recordBook(path:entry.path,kind:kind,id:id,pagesJson:jsonEncode(pages.map((x)=>x.toJson()).toList()),firstImage:null,folder:folder,size:st.size,mtime:mtime,cacheHit:false,loadCover:()async=>Uint8List(0));
              }
            }catch(e){failedPaths.add(entry.path);errors.add('${p.basename(entry.path)}: $e');}
          }
        }
        await walk(Directory(source.path));
        reachableSourceIds.add(source.id);
      }catch(e){errors.add('${source.name}: $e');}
    }
    await db.transaction((tx)async{
      for(final row in pendingBooks){await tx.insert('books',row,conflictAlgorithm:ConflictAlgorithm.replace);}
      for(final row in pendingCovers){await tx.insert('covers',row,conflictAlgorithm:ConflictAlgorithm.replace);}
      for(final row in pendingCache){await tx.insert('scan_cache',row,conflictAlgorithm:ConflictAlgorithm.replace);}
      for(final row in await tx.query('books',columns:['id','path','source'])){
        final id=row['id'] as String;
        if(allFoundIds.contains(id))continue;
        final src=row['source'] as String;
        final rowPath=row['path'] as String;
        if(reachableSourceIds.contains(src)&&!failedPaths.contains(rowPath)){
          await tx.delete('progress',where:'id=?',whereArgs:[id]);
        }
        await tx.delete('covers',where:'id=?',whereArgs:[id]);
        await tx.delete('books',where:'id=?',whereArgs:[id]);
        await tx.delete('scan_cache',where:'id=?',whereArgs:[id]);
      }
      for(final cRow in scanCache.values){
        final cSrc=cRow['source'] as String;
        final cPath=cRow['path'] as String;
        if(!reachableSourceIds.contains(cSrc)||!seenCachePaths.contains(cPath)||failedPaths.contains(cPath)){
          await tx.delete('scan_cache',where:'path=?',whereArgs:[cPath]);
        }
      }
      await tx.execute('DELETE FROM scan_cache WHERE id NOT IN (SELECT id FROM books)');
      await tx.execute('DELETE FROM covers WHERE id NOT IN (SELECT id FROM books)');
    });
    if(errors.isNotEmpty)throw StateError(errors.join('\n'));
  }
}
