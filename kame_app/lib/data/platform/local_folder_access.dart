import 'dart:io';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../core/models.dart';

const Set<String> supportedImportExtensions = {
  '.cbz',
  '.zip',
  '.epub',
  '.pdf',
  '.txt',
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.gif',
  '.bmp',
};

bool isSupportedImportFileName(String name) =>
    supportedImportExtensions.contains(p.extension(name).toLowerCase());

// iOS security-scoped bookmarks can implement this boundary without changing
// scanner/reader code. Android supplies persisted document-tree grants.
abstract class LocalFolderAccess {
  Future<LocalFolderSource?> pickFolder();
  Future<void> refresh(LocalFolderSource source);
  Future<void> cleanup(LocalFolderSource source);
  Future<LocalFolderSource?> importFiles();
}
class DeviceLocalFolderAccess implements LocalFolderAccess {
  @override Future<void> cleanup(LocalFolderSource source)async {
    final dir=Directory(source.path);
    if(!await dir.exists())return;
    final support=await getApplicationSupportDirectory();
    final target=await dir.resolveSymbolicLinks();
    final roots=[p.join(support.path,'imports'),p.join(support.parent.path,'files','libraries')];
    for(final root in roots){
      final managed=Directory(root);
      if(await managed.exists()&&p.isWithin(await managed.resolveSymbolicLinks(),target)){
        await Directory(target).delete(recursive:true);return;
      }
    }
  }
  static const channel=MethodChannel('dev.kame/storage');
  @override Future<LocalFolderSource?> pickFolder()async {
    if(Platform.isAndroid){
      final result=await channel.invokeMapMethod<String,dynamic>('pickFolder');
      return result==null?null:LocalFolderSource.fromJson(Map<String,dynamic>.from(result));
    }
    // Until a security-scoped bookmark implementation is supplied, import is
    // the durable iOS path. Do not store an ephemeral document-provider path.
    return importFiles();
  }
  @override Future<void> refresh(LocalFolderSource source)async{
    if(Platform.isAndroid&&source.uri!=null){await channel.invokeMethod('refresh',source.toJson());}
  }
  @override Future<LocalFolderSource?> importFiles()async {
    // Use FileType.any on Android because MimeTypeMap omits/mismatches .epub and .cbz
    // in many document providers, which disables them when EXTRA_MIME_TYPES is set.
    final result=await FilePicker.pickFiles(type:FileType.any);
    if(result.isEmpty)return null;
    final supported=result.where((file)=>isSupportedImportFileName(file.name)).toList();
    if(supported.isEmpty){
      throw const FormatException('지원하지 않는 파일 형식입니다 (EPUB, CBZ, ZIP, PDF, TXT, 이미지 지원)');
    }
    final id=DateTime.now().microsecondsSinceEpoch.toString();
    final dir=Directory(p.join((await getApplicationSupportDirectory()).path,'imports',id));await dir.create(recursive:true);
    for(final file in supported){
      final destination=File(p.join(dir.path,p.basename(file.name)));
      final srcPath=file.path;
      if(srcPath!=null&&srcPath.isNotEmpty&&await File(srcPath).exists()){
        await File(srcPath).copy(destination.path);
      }else{
        await destination.writeAsBytes(await file.readAsBytes());
      }
    }
    return LocalFolderSource(id:id,name:'가져온 책',path:dir.path,kind:'import');
  }
}
