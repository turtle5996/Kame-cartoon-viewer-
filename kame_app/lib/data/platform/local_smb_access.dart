import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import '../../core/models.dart';

abstract class LocalSmbAccess {
  Future<void> probe(String host,int port);
  Future<List<String>> listShares({required String host,required int port,required String username,required String password});
  Future<LocalFolderSource> connect({required String host,required int port,required String username,required String password,required String share,required String subpath,required String name});
}
class DeviceLocalSmbAccess implements LocalSmbAccess {
  static const channel=MethodChannel('dev.kame/storage');
  static final _controls=RegExp(r'[\x00-\x1f\x7f]');
  static void _plain(String value,String label){if(_controls.hasMatch(value))throw FormatException('$label에 제어 문자를 사용할 수 없습니다');}
  static void validateHostPort(String host,int port){
    _plain(host,'서버 주소');
    if(host.isEmpty||host.length>253||host.contains('/')||host.contains('\\')||host.contains(' ')||host.startsWith('-')||port<1||port>65535)throw const FormatException('올바른 서버 주소와 포트를 입력하세요');
    final ipv6=InternetAddress.tryParse(host)?.type==InternetAddressType.IPv6;
    final hostname=RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$').hasMatch(host);
    if(!ipv6&&!hostname)throw const FormatException('올바른 서버 주소를 입력하세요');
  }
  static String normalizeSubpath(String value){
    _plain(value,'하위 경로');
    if(value.startsWith('/')||value.contains('\\')||value.contains('"')||value.contains(';'))throw const FormatException('올바른 하위 경로를 입력하세요');
    final parts=value.split('/');if(parts.any((x)=>x=='.'||x=='..'))throw const FormatException('상위 경로는 사용할 수 없습니다');
    return parts.where((x)=>x.isNotEmpty).join('/');
  }
  static void validateCredentials(String username,String password){_plain(username,'아이디');_plain(password,'비밀번호');}
  static void validateShare(String share){_plain(share,'공유폴더');if(share.isEmpty||share.contains('/')||share.contains('\\')||share.contains('"')||share.contains(';'))throw const FormatException('올바른 공유폴더 이름을 입력하세요');}
  static void validateName(String name){_plain(name,'저장소 이름');if(name.trim().isEmpty||name.trim().length>80)throw const FormatException('저장소 이름은 1~80자로 입력하세요');}
  static String sourceId(String host,int port,String share,String subpath)=>'smb_${sha256.convert(utf8.encode('$host:$port\n$share\n${normalizeSubpath(subpath)}'))}';
  static void _android(){if(!Platform.isAndroid)throw UnsupportedError('이 플랫폼은 아직 SMB 연결을 지원하지 않습니다. 향후 iOS native SMB channel이 필요합니다.');}
  @override Future<void> probe(String host,int port)async{validateHostPort(host,port);final socket=await Socket.connect(host,port,timeout:const Duration(seconds:3));socket.destroy();}
  @override Future<List<String>> listShares({required String host,required int port,required String username,required String password})async{
    validateHostPort(host,port);validateCredentials(username,password);_android();
    return (await channel.invokeListMethod<String>('smbShares',{'host':host,'port':port,'username':username,'password':password}))??[];
  }
  @override Future<LocalFolderSource> connect({required String host,required int port,required String username,required String password,required String share,required String subpath,required String name})async{
    validateHostPort(host,port);validateCredentials(username,password);validateShare(share);validateName(name);final normalized=normalizeSubpath(subpath);_android();
    final id=sourceId(host,port,share,normalized);
    final result=await channel.invokeMapMethod<String,dynamic>('smbConnect',{'host':host,'port':port,'username':username,'password':password,'share':share,'subpath':normalized,'name':name.trim(),'id':id});
    if(result==null)throw StateError('SMB 다운로드 결과가 없습니다');
    return LocalFolderSource(id:id,name:name.trim(),path:result['path'] as String,kind:'smb',host:host,port:port,share:share,subpath:normalized);
  }
}
