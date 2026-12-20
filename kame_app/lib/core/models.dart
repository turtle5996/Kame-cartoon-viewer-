import 'dart:convert';

enum LibraryMode { local, server }
class SavedServer {
  final String url;
  const SavedServer(this.url);
  static String normalize(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !['http','https'].contains(uri.scheme) || uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw const FormatException('http:// 또는 https:// 서버 주소를 입력하세요');
    }
    return uri.toString().replaceAll(RegExp(r'/+$'), '');
  }
}
class LocalFolderSource {
  final String id, name, path, kind, host, share, subpath;
  final int port;
  final String? uri;
  const LocalFolderSource({required this.id, required this.name, required this.path, this.uri, this.kind='folder', this.host='', this.port=445, this.share='', this.subpath=''});
  Map<String,dynamic> toJson()=>{'id':id,'name':name,'path':path,'uri':uri,'kind':kind,'host':host,'port':port,'share':share,'subpath':subpath};
  factory LocalFolderSource.fromJson(Map<String,dynamic> j)=>LocalFolderSource(id:j['id'],name:j['name'],path:j['path'],uri:j['uri'],kind:j['kind']??'folder',host:j['host']??'',port:j['port']??445,share:j['share']??'',subpath:j['subpath']??'');
}
class Book {
  final String id,title,kind;
  final List<String> folder;
  final bool available,finished;
  final double fraction;
  final int updated,cover;
  const Book({required this.id,required this.title,required this.kind,this.folder=const [],this.available=true,this.finished=false,this.fraction=0,this.updated=0,this.cover=0});
  factory Book.fromJson(Map<String,dynamic> j)=>Book(id:j['id'],title:j['title'],kind:j['kind'],folder:List<String>.from(j['folder']??[]),available:j['available']!=false,finished:j['finished']==true,fraction:(j['fraction']??0).toDouble(),updated:(j['updated']??0) as int,cover:(j['cover']??0) as int);
  Map<String,dynamic> toJson()=>{'id':id,'title':title,'kind':kind,'folder':folder,'available':available,'finished':finished,'fraction':fraction,'updated':updated,'cover':cover};
}
class PageItem {
  final String name,kind;
  const PageItem(this.name,this.kind);
  factory PageItem.fromJson(Map<String,dynamic> j)=>PageItem(j['name']??'',j['kind']??'image');
  Map<String,dynamic> toJson()=>{'name':name,'kind':kind};
}
class BookManifest {
  final String id,kind;
  final List<PageItem> pages;
  final Map<String,dynamic> position;
  const BookManifest({required this.id,required this.kind,required this.pages,this.position=const {}});
  factory BookManifest.fromJson(String id,Map<String,dynamic> j)=>BookManifest(id:id,kind:j['kind'],pages:(j['pages'] as List).map((p)=>PageItem.fromJson(Map<String,dynamic>.from(p))).toList(),position:Map<String,dynamic>.from(j['position']??{}));
}
class ReaderSettings {
  String theme,spread,direction,transition,orientationLock;
  bool coverSingle,alwaysShowChrome;
  double font,line;
  Map<String,Map<String,dynamic>> folderSettings;
  ReaderSettings({this.theme='light',this.spread='auto',this.direction='ltr',this.transition='curl',this.orientationLock='auto',this.coverSingle=false,this.alwaysShowChrome=false,this.font=19,this.line=1.9,Map<String,Map<String,dynamic>>? folderSettings}):folderSettings=folderSettings??{};
  bool get autoRotate=>orientationLock=='auto';
  static String scopeKey(Book book)=>book.folder.isEmpty?'b:${book.id}':'f:${jsonEncode(book.folder)}';
  static dynamic valid(String key,dynamic value){
    if(key=='spread'&&['auto','single','double'].contains(value))return value;
    if(key=='direction'&&['ltr','rtl'].contains(value))return value;
    if(key=='transition'&&['none','slide','curl','scroll'].contains(value))return value;
    if(key=='orientationLock'&&['auto','locked','portrait','landscape'].contains(value))return value;
    if(key=='coverSingle'&&value is bool)return value;
    if(key=='alwaysShowChrome'&&value is bool)return value;
    if(key=='font'&&value is num&&value.isFinite)return value.toDouble().clamp(14.0,32.0);
    if(key=='line'&&value is num&&[1.5,1.9,2.3].contains(value))return value.toDouble();
    return null;
  }
  static Map<String,Map<String,dynamic>> parseFolders(dynamic raw){
    final result=<String,Map<String,dynamic>>{};
    if(raw is! Map)return result;
    for(final entry in raw.entries){
      if(entry.key is! String||entry.value is! Map)continue;
      final row=<String,dynamic>{};
      for(final item in (entry.value as Map).entries){
        if(item.key is! String)continue;
        final value=valid(item.key as String,item.value);
        if(value!=null)row[item.key as String]=value;
      }
      if(row.isNotEmpty)result[entry.key as String]=row;
    }
    return result;
  }
  bool hasOverride(Book book)=>folderSettings[scopeKey(book)]?.isNotEmpty??false;
  ReaderSettings effectiveFor(Book? book){
    if(book==null)return this;
    final row=folderSettings[scopeKey(book)]??{};
    return ReaderSettings(theme:theme,spread:row['spread']??spread,direction:row['direction']??direction,transition:row['transition']??transition,orientationLock:row['orientationLock']??orientationLock,coverSingle:row['coverSingle']??coverSingle,alwaysShowChrome:row['alwaysShowChrome']??alwaysShowChrome,font:row['font']??font,line:row['line']??line,folderSettings:folderSettings);
  }
  ReaderSettings copyWithGlobal({String? theme,String? spread,String? direction,String? transition,String? orientationLock,bool? coverSingle,bool? alwaysShowChrome,double? font,double? line})=>ReaderSettings(theme:theme??this.theme,spread:spread??this.spread,direction:direction??this.direction,transition:transition??this.transition,orientationLock:orientationLock??this.orientationLock,coverSingle:coverSingle??this.coverSingle,alwaysShowChrome:alwaysShowChrome??this.alwaysShowChrome,font:font??this.font,line:line??this.line,folderSettings:folderSettings);
  ReaderSettings clone()=>ReaderSettings(theme:theme,spread:spread,direction:direction,transition:transition,orientationLock:orientationLock,coverSingle:coverSingle,alwaysShowChrome:alwaysShowChrome,font:font,line:line,folderSettings:{for(final entry in folderSettings.entries)entry.key:Map<String,dynamic>.from(entry.value)});
  bool sameEffectiveValues(ReaderSettings other)=>theme==other.theme&&spread==other.spread&&direction==other.direction&&transition==other.transition&&orientationLock==other.orientationLock&&coverSingle==other.coverSingle&&alwaysShowChrome==other.alwaysShowChrome&&font==other.font&&line==other.line;
  void setBookSetting(Book book,String key,dynamic value){
    final clean=valid(key,value);
    if(clean!=null)(folderSettings[scopeKey(book)]??=<String,dynamic>{})[key]=clean;
  }
  void clearBookOverride(Book book)=>folderSettings.remove(scopeKey(book));
  factory ReaderSettings.fromJson(Map<String,dynamic> j)=>ReaderSettings(theme:j['theme']=='dark'?'dark':'light',spread:valid('spread',j['spread'])??'auto',direction:valid('direction',j['direction'])??'ltr',transition:valid('transition',j['transition'])??'none',orientationLock:valid('orientationLock',j['orientationLock'])??'auto',coverSingle:valid('coverSingle',j['coverSingle'])??false,alwaysShowChrome:valid('alwaysShowChrome',j['alwaysShowChrome'])??false,font:valid('font',j['font'])??19.0,line:valid('line',j['line'])??1.9,folderSettings:parseFolders(j['folderSettings']));
  Map<String,dynamic> toJson()=>{'theme':theme,'spread':spread,'direction':direction,'transition':transition,'orientationLock':orientationLock,'coverSingle':coverSingle,'alwaysShowChrome':alwaysShowChrome,'font':font,'line':line,'fit':'screen','folderSettings':parseFolders(folderSettings)};
  @override String toString()=>jsonEncode(toJson());
}
