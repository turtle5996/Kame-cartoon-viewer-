import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../data/platform/local_folder_access.dart';
import '../data/platform/local_smb_access.dart';
import '../data/repository/library_repository.dart';
import '../data/repository/local_library_repository.dart';
import '../data/repository/server_library_repository.dart';
import 'models.dart';
class AppController extends ChangeNotifier {
  final LocalLibraryRepository local;
  final LocalFolderAccess folders;
  final LocalSmbAccess smb;
  final FlutterSecureStorage secure;
  LibraryMode? mode;
  LibraryRepository? repository;
  ReaderSettings settings=ReaderSettings();
  List<Book> books=[];
  Map<String,dynamic> me={};
  String serverUrl='';
  AppController(this.local,{LocalFolderAccess? folders,LocalSmbAccess? smb,this.secure=const FlutterSecureStorage()}):folders=folders??DeviceLocalFolderAccess(),smb=smb??DeviceLocalSmbAccess();
  final _covers=<String,Future<Uint8List?>>{};
  static bool _looksLikeImage(Uint8List bytes) {
    if (bytes.length < 4) return false;
    // JPEG, PNG, GIF, BMP, WebP (RIFF....WEBP)
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return true;
    if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) return true;
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38) return true;
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) return true;
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 &&
        bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50) {
      return true;
    }
    return false;
  }
  Future<Uint8List?> loadCover(Book book) {
    final key='${identityHashCode(repository)}:${book.id}:${book.cover}';
    final cached=_covers.remove(key);
    if(cached!=null){_covers[key]=cached;return cached;}
    final result=()async{try{
      if(mode==LibraryMode.local)return await local.cover(book.id);
      if(book.kind=='pdf'||book.kind=='txt'||!book.available)return null;
      final bytes=await repository?.page(book.id,book.cover);
      if(book.kind=='epub'&&bytes!=null&&!_looksLikeImage(bytes))return null;
      return bytes;
    }catch(_){return null;}}();
    _covers[key]=result;
    if(_covers.length>150)_covers.remove(_covers.keys.first);
    return result;
  }
  Future<void> removeLocalSource(LocalFolderSource source)async{
    await local.removeSource(source.id);
    await folders.cleanup(source);
    _covers.clear();
    if(repository!=null)await refresh();
  }
  Future<void> initialize()async {
    serverUrl=await local.getValue('serverUrl')??'';
    settings=await local.settings();
    final saved=await local.getValue('mode');
    if(saved=='local'){await useLocal();}
    else if(saved=='server'&&serverUrl.isNotEmpty){
      try{final repo=server(serverUrl,true);final raw=await secure.read(key:'session:$serverUrl');if(raw!=null)await repo.restoreCookies(List<String>.from(jsonDecode(raw)));await useServer(repo);}catch(_){mode=null;repository=null;}
    }
    notifyListeners();
  }
  ServerLibraryRepository server(String url,bool remember)=>ServerLibraryRepository(url,persistCookies:(cookies)async{
    final key='session:${SavedServer.normalize(url)}';
    if(remember&&cookies.isNotEmpty){await secure.write(key:key,value:jsonEncode(cookies));}else{await secure.delete(key:key);}
  });
  Future<void> useLocal()async {mode=LibraryMode.local;repository=local;me={'username':'기기 내부 서재','admin':false};settings=await local.settings();await local.setValue('mode','local');await refresh();}
  Future<void> useServer(ServerLibraryRepository repo)async {
    final user=await repo.me();final prefs=await repo.settings();final list=await repo.books();
    serverUrl=repo.baseUrl;await local.setValue('serverUrl',serverUrl);await local.setValue('mode','server');mode=LibraryMode.server;repository=repo;me=user;settings=prefs;books=list;notifyListeners();
  }
  Future<void> chooseMode()async{mode=null;repository=null;books=[];_covers.clear();await local.setValue('mode',null);notifyListeners();}
  Future<void> refresh()async{books=await repository!.books();notifyListeners();}
  void changed()=>notifyListeners();
  Future<void> saveSettings()async{notifyListeners();await repository!.saveSettings(settings);}
  Future<void> scan()async {
    final disconnected=<String>{};
    final refreshErrors=<String>[];
    if(mode==LibraryMode.local){
      for(final source in await local.sources()){
        try{await folders.refresh(source);}catch(e){disconnected.add(source.id);refreshErrors.add('${source.name}: $e');}
      }
    }
    Object? scanError;
    try{
      if(mode==LibraryMode.local&&repository==local){
        await local.scan(disconnectedSourceIds:disconnected);
      }else{
        await repository!.scan();
      }
    }catch(e){
      scanError=e;
    }finally{
      await refresh();
    }
    if(refreshErrors.isNotEmpty||scanError!=null){
      final parts=<String>[...refreshErrors,if(scanError!=null)'$scanError'];
      throw StateError(parts.join('\n'));
    }
  }
  Future<void> logout({bool all=false})async {
    if(repository is ServerLibraryRepository){await (repository as ServerLibraryRepository).logout(all:all);}
    await chooseMode();
  }
}
