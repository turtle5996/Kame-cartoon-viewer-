import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:cookie_jar/cookie_jar.dart';
import '../../core/models.dart';
import 'library_repository.dart';

class ServerLibraryRepository implements LibraryRepository {
  final String baseUrl;
  final http.Client client;
  final CookieJar cookies;
  final Future<void> Function(List<String>)? persistCookies;
  ServerLibraryRepository(String url,{http.Client? client,CookieJar? cookies,this.persistCookies}):baseUrl=SavedServer.normalize(url),client=client??http.Client(),cookies=cookies??CookieJar();
  Uri uri(String path)=>Uri.parse('$baseUrl/api$path');
  Future<void> restoreCookies(List<String> saved)async {
    await cookies.saveFromResponse(uri('/'),saved.map(Cookie.fromSetCookieValue).toList());
  }
  Future<http.Response> request(String path,{String method='GET',dynamic body})async {
    final target=uri(path);final req=http.Request(method,target);
    req.headers['cookie']=(await cookies.loadForRequest(target)).map((c)=>'${c.name}=${c.value}').join('; ');
    if(body!=null){req.headers['content-type']='application/json';req.body=jsonEncode(body);}
    final response=await http.Response.fromStream(await client.send(req).timeout(const Duration(minutes:30)));
    final set=response.headers['set-cookie'];
    if(set!=null){
      final parsed=set.split(RegExp(r',(?=\s*[^;,=]+=[^;,]*)')).map(Cookie.fromSetCookieValue).toList();
      await cookies.saveFromResponse(target,parsed);
      await persistCookies?.call((await cookies.loadForRequest(target)).map((c)=>c.toString()).toList());
    }
    if(response.statusCode>=400){
      String message='서버 요청 실패 (${response.statusCode})';
      try{message=jsonDecode(utf8.decode(response.bodyBytes))['error']??message;}catch(_){}
      throw HttpException(message);
    }
    return response;
  }
  Future<dynamic> api(String path,{String method='GET',dynamic body})async {
    final r=await request(path,method:method,body:body);
    return r.bodyBytes.isEmpty?null:jsonDecode(utf8.decode(r.bodyBytes));
  }
  Future<void> login(String username,String password,bool remember,{bool setup=false})async {
    final body={'username':username,'password':password,'remember':remember};
    if(setup)await api('/setup',method:'POST',body:body);
    await api('/login',method:'POST',body:body);
  }
  Future<Map<String,dynamic>> me()async=>Map<String,dynamic>.from(await api('/me'));
  Future<void> logout({bool all=false})async{try{await api(all?'/sessions':'/logout',method:all?'DELETE':'POST');}catch(_){/* Local logout remains available offline. */}finally{await cookies.deleteAll();await persistCookies?.call([]);}}
  @override Future<List<Book>> books()async=>(await api('/books') as List).map((j)=>Book.fromJson(j)).toList();
  @override Future<BookManifest> manifest(String id)async=>BookManifest.fromJson(id,await api('/books/${Uri.encodeComponent(id)}'));
  @override Future<Uint8List> page(String id,int index)async=>(await request('/books/${Uri.encodeComponent(id)}/pages/$index')).bodyBytes;
  @override Future<void> saveProgress(String id,Map<String,dynamic> position,double fraction)async{await api('/books/${Uri.encodeComponent(id)}/progress',method:'PUT',body:{'position':position,'fraction':fraction,'finished':fraction>=1});}
  @override Future<void> resetProgress(List<String> ids)async{for(var i=0;i<ids.length;i+=5000){await api('/progress/reset',method:'POST',body:{'ids':ids.skip(i).take(5000).toList()});}}
  @override Future<ReaderSettings> settings()async=>ReaderSettings.fromJson(await api('/settings'));
  @override Future<void> saveSettings(ReaderSettings value)async{await api('/settings',method:'PUT',body:value.toJson());}
  @override Future<void> scan()async{await api('/scan',method:'POST');}
}
