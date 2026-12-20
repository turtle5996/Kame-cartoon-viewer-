import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:kame_app/ui/screens/reader_screen.dart';
import 'package:kame_app/ui/screens/settings_screen.dart';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:kame_app/core/app_controller.dart';
import 'package:kame_app/core/epub_parser.dart';
import 'package:kame_app/data/platform/foldable_posture.dart';
import 'package:kame_app/data/platform/local_folder_access.dart';
import 'package:kame_app/data/platform/local_smb_access.dart';
import 'package:kame_app/data/platform/orientation_lock.dart';
import 'package:kame_app/core/models.dart';
import 'package:kame_app/core/navigation.dart';
import 'package:kame_app/core/text_decoder.dart';
import 'package:kame_app/data/repository/local_library_repository.dart';
import 'package:kame_app/data/repository/server_library_repository.dart';
import 'package:kame_app/ui/screens/home_shell.dart';
import 'package:kame_app/ui/screens/mode_select_screen.dart';
import 'package:kame_app/ui/theme/kame_theme.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();sqfliteFfiInit();
  late LocalLibraryRepository local;
  setUp(()async{local=await LocalLibraryRepository.open(inMemoryDatabasePath,factory:databaseFactoryFfi);});
  tearDown(()async{await local.db.close();});
  test('SMB source JSON remains compatible and never stores credentials',()async{
    final old=LocalFolderSource.fromJson({'id':'old','name':'Old','path':'/tmp/old'});
    expect(old.kind,'folder');expect(old.port,445);
    const source=LocalFolderSource(id:'smb_id',name:'Books',path:'/tmp/books',kind:'smb',host:'nas.local',share:'Books',subpath:'comics');
    final encoded=jsonEncode(source.toJson());
    expect(encoded,contains('nas.local'));expect(encoded,contains('comics'));
    expect(encoded, isNot(contains('password')));expect(encoded,isNot(contains('username')));
    await local.addSource(old);await local.addSource(source);await local.addSource(const LocalFolderSource(id:'smb_id',name:'Renamed',path:'/tmp/new',kind:'smb'));
    final all=await local.sources();expect(all.length,2);expect(all.last.name,'Renamed');expect(all.last.path,'/tmp/new');
  });
  test('SMB validation and TCP probe',()async{
    final server=await ServerSocket.bind(InternetAddress.loopbackIPv4,0);
    addTearDown(server.close);
    final access=DeviceLocalSmbAccess();
    await access.probe('127.0.0.1',server.port);
    expect(DeviceLocalSmbAccess.sourceId('nas',445,'Books','a//b'),DeviceLocalSmbAccess.sourceId('nas',445,'Books','a/b'));
    for(final host in ['-bad','bad/host','']){await expectLater(access.probe(host,445),throwsFormatException);}
    await expectLater(access.probe('localhost',0),throwsFormatException);
    expect(()=>DeviceLocalSmbAccess.validateShare('bad/name'),throwsFormatException);
    expect(()=>DeviceLocalSmbAccess.normalizeSubpath('../bad'),throwsFormatException);
    expect(()=>DeviceLocalSmbAccess.validateName('  '),throwsFormatException);
    await server.close();
    await expectLater(access.probe('127.0.0.1',server.port),throwsA(isA<SocketException>()));
  });
  test('SMB re-download updates source and preserves progress through scan and disconnect',()async{
    final tmp=await Directory.systemTemp.createTemp('kame-smb-');
    final previous=PathProviderPlatform.instance;
    PathProviderPlatform.instance=_TestPaths('${tmp.path}/support');
    addTearDown(()async{PathProviderPlatform.instance=previous;await tmp.delete(recursive:true);});
    final fake=_FakeSmb(tmp);final app=AppController(local,smb:fake);
    await app.useLocal();
    var source=await fake.connect(host:'nas',port:445,username:'',password:'',share:'Books',subpath:'',name:'First');
    await local.addSource(source);await app.scan();
    final book=(await local.books()).single;await local.saveProgress(book.id,{'offset':.4},.4);
    source=await fake.connect(host:'nas',port:445,username:'',password:'',share:'Books',subpath:'',name:'Renamed');
    await local.addSource(source);await app.scan();
    expect((await local.sources()).single.name,'Renamed');
    expect((await local.books()).single.available,isTrue);
    expect((await local.manifest(book.id)).position['offset'],.4);
    await app.removeLocalSource(source);
    expect(await Directory(source.path).exists(),isFalse);
    expect(await local.books(),isEmpty);
    final savedPr=await local.db.query('progress',where:'id=?',whereArgs:[book.id]);
    expect(savedPr.length,1);
    expect(jsonDecode(savedPr.first['position'] as String)['offset'],.4);
  });
  testWidgets('Local SMB three stages connect, prefill refresh, and disconnect through UI',(tester)async{
    final tmp=(await tester.runAsync(()=>Directory.systemTemp.createTemp('kame-smb-ui-')))!;
    final previous=PathProviderPlatform.instance;
    PathProviderPlatform.instance=_TestPaths('${tmp.path}/support');
    addTearDown(()async{PathProviderPlatform.instance=previous;await tmp.delete(recursive:true);});
    final fake=_FakeSmb(tmp);final app=AppController(local,smb:fake);
    await tester.runAsync(()=>app.useLocal());
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:Scaffold(body:SettingsScreen(controller:app))));
    Future<void> settleLocal()async{for(var i=0;i<80;i++){await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:25)));await tester.pump();final buttons=tester.widgetList<OutlinedButton>(find.byType(OutlinedButton)).toList();if(i>0&&(buttons.isEmpty||buttons.any((b)=>b.onPressed!=null)))break;}}
    await settleLocal();
    Future<void> tapText(String text)async{final finder=find.text(text).last;await tester.scrollUntilVisible(finder,200,scrollable:find.byType(Scrollable).first);await tester.pump();await tester.tap(finder);await settleLocal();}
    Future<void> enter(String label,String value)async{final finder=find.widgetWithText(TextField,label);await tester.scrollUntilVisible(finder,200,scrollable:find.byType(Scrollable).first);await tester.pump();await tester.enterText(finder,value);await tester.pump();}
    await enter('서버 주소',' nas.local ');
    await tapText('서버 확인');expect(fake.probes,1);
    await enter('SMB 비밀번호','secret-pass');
    await tapText('공유폴더 불러오기');expect(fake.listings,1);
    final dropdown=find.byType(DropdownButtonFormField<String>);
    await tester.scrollUntilVisible(dropdown,200,scrollable:find.byType(Scrollable).first);await tester.pump();await tester.tap(dropdown);await tester.pumpAndSettle();
    await tester.tap(find.text('Books').last);await tester.pumpAndSettle();
    await enter('저장소 표시 이름','내 SMB 서재');
    await tapText('SMB 저장소 연결');
    expect(fake.connections,1);
    final saved=await tester.runAsync(()=>local.sources());
    expect(saved!.single.kind,'smb');
    expect(saved.single.host,'nas.local');
    await tester.scrollUntilVisible(find.textContaining('SMB · nas.local:445 / Books'),-200,scrollable:find.byType(Scrollable).first);
    expect(find.textContaining('SMB · nas.local:445 / Books'),findsOneWidget);
    await tapText('다시 내려받기');
    expect(find.text('내 SMB 서재'),findsWidgets);
    await tester.scrollUntilVisible(find.text('연결 해제').last,-200,scrollable:find.byType(Scrollable).first);
    await tapText('연결 해제');
    await tester.tap(find.text('연결 해제').last);
    await settleLocal();
    expect(await tester.runAsync(()=>local.sources()),isEmpty);
    final after=await tester.runAsync(()=>local.books());
    expect(after,isEmpty);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  test('Korean NFC/NFD natural ordering',(){
    expect(compareKoreanNatural('가','가'),0);
    expect(['10화','2화','1화']..sort(compareKoreanNatural),['1화','2화','10화']);
  });
  test('UTF8 UTF16LE/BE EUC-KR CP949',(){
    expect(decodeBookText(utf8.encode('한글 😀')),'한글 😀');
    expect(decodeBookText([255,254,0x5c,0xd5,0,0xac]),'한가');
    expect(decodeBookText([254,255,0xd5,0x5c,0xac,0]),'한가');
    expect(decodeBookText([0xc7,0xd1,0xb1,0xdb]),'한글');
    expect(decodeBookText([0x81,0x41]),'갂');
  });
  test('wide pages and preceding portraits isolate; backward never skips',(){
    expect(isWideDimensions(200,100),isTrue);expect(isWideDimensions(100,100),isFalse);
    final wide=[false,true,false,false,false,true,false];
    final starts=<int>[];var i=0;
    while(i<wide.length){starts.add(i);i=nextPage(i,wide,true);}
    expect(starts,[0,1,2,4,5,6]);expect(spreadCount(0,wide,true),1);expect(spreadCount(2,wide,true),2);
    for(var n=1;n<starts.length;n++){expect(previousPage(starts[n],wide,true),starts[n-1]);}
    expect(previousPage(3,wide,false),2);
  });
  test('coverSingle and soloPages shift spreads cleanly and reconstruct backward turns',(){
    final portraits=List.filled(6,false);
    final coverStarts=<int>[];var i=0;
    while(i<portraits.length){coverStarts.add(i);i=nextPage(i,portraits,true,firstSingle:true);}
    expect(coverStarts,[0,1,3,5]);
    for(var n=1;n<coverStarts.length;n++){expect(previousPage(coverStarts[n],portraits,true,firstSingle:true),coverStarts[n-1]);}
    final shifted=<int>[];i=0;
    final wideAfter=[false,false,true,false,false,false];
    final solos=<int>{3};
    while(i<wideAfter.length){shifted.add(i);i=nextPage(i,wideAfter,true,firstSingle:false,soloPages:solos);}
    expect(shifted,[0,2,3,4]);
    for(var n=1;n<shifted.length;n++){expect(previousPage(shifted[n],wideAfter,true,firstSingle:false,soloPages:solos),shifted[n-1]);}
    expect(isSoloIndex(0,firstSingle:true,soloPages:{0}),isFalse);
    expect(spreadCount(0,portraits,true,firstSingle:true,soloPages:{0}),2);
  });
  test('settings normalization and orientation serialization',(){
    final s=ReaderSettings.fromJson({'theme':'bad','spread':'bad','direction':'bad','transition':'bad','font':100,'orientationLock':'landscape','coverSingle':true});
    expect(s.theme,'light');expect(s.spread,'auto');expect(s.direction,'ltr');expect(s.transition,'none');expect(s.font,32);
    expect(s.coverSingle,isTrue);expect(s.autoRotate,isFalse);
    expect(s.toJson()['orientationLock'],'landscape');expect(s.toJson()['coverSingle'],isTrue);
    final locked=ReaderSettings.fromJson({'orientationLock':'locked'});
    expect(locked.orientationLock,'locked');expect(locked.autoRotate,isFalse);
    expect(ReaderSettings.fromJson({'orientationLock':'auto'}).autoRotate,isTrue);
    expect(ReaderSettings.fromJson({'orientationLock':'bad','coverSingle':'yes'}).orientationLock,'auto');
    expect(ReaderSettings.fromJson({'coverSingle':'yes'}).coverSingle,isFalse);
    expect(appDefaultOrientations,[DeviceOrientation.portraitUp,DeviceOrientation.landscapeLeft,DeviceOrientation.landscapeRight]);
    expect(readerOrientations('auto'),[DeviceOrientation.portraitUp,DeviceOrientation.landscapeLeft,DeviceOrientation.landscapeRight]);
    expect(readerOrientations('portrait'),[DeviceOrientation.portraitUp]);
    expect(readerOrientations('landscape'),[DeviceOrientation.landscapeLeft,DeviceOrientation.landscapeRight]);
    expect(readerOrientations('locked',size:const Size(400,800)),[DeviceOrientation.portraitUp]);
    expect(readerOrientations('locked',size:const Size(800,400)),[DeviceOrientation.landscapeLeft,DeviceOrientation.landscapeRight]);
    for(final mode in ['auto','locked','portrait','landscape','other']){
      expect(readerOrientations(mode),isNot(contains(DeviceOrientation.portraitDown)));
      expect(readerOrientations(mode,size:const Size(800,400)),isNot(contains(DeviceOrientation.portraitDown)));
    }
  });
  testWidgets('orientation selector supports auto, portrait, landscape, locked and syncs on foldable posture change',(tester)async{
    final calls=<Map<String,dynamic>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      orientationChannel,
      (call)async{
        calls.add({'method':call.method,'args':Map<String,dynamic>.from(call.arguments as Map)});
        return null;
      },
    );
    addTearDown((){
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(orientationChannel,null);
    });
    await applyAppOrientation('portrait',useNativeChannel:true);
    await applyAppOrientation('landscape',useNativeChannel:true);
    await applyAppOrientation('locked',useNativeChannel:true);
    await applyAppOrientation('auto',useNativeChannel:true);
    expect(calls,[
      {'method':'setOrientationMode','args':{'mode':'portrait'}},
      {'method':'setOrientationMode','args':{'mode':'landscape'}},
      {'method':'setOrientationMode','args':{'mode':'locked'}},
      {'method':'setOrientationMode','args':{'mode':'auto'}},
    ]);

    calls.clear();
    final saved=<String>[];
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
      if(r.url.path=='/api/settings'&&r.method=='PUT'){
        final body=jsonDecode(r.body) as Map<String,dynamic>;
        saved.add('${body['orientationLock']}');
        return http.Response('{}',200);
      }
      return http.Response('{}',200);
    }));
    final controller=AppController(local,postureDebounce:Duration.zero)..repository=repo;
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(child:StatefulBuilder(builder:(ctx,setState)=>ReadingSettings(controller:controller,onChanged:()=>setState((){})),)))));
    expect(find.text('화면 회전'),findsOneWidget);
    expect(find.text('자동 회전'),findsOneWidget);
    expect(find.text('세로 고정'),findsOneWidget);
    expect(find.text('가로 고정'),findsOneWidget);
    expect(find.text('현재 방향 고정'),findsOneWidget);

    await tester.tap(find.text('세로 고정'));
    await tester.pumpAndSettle();
    expect(controller.settings.orientationLock,'portrait');
    expect(controller.settings.autoRotate,isFalse);

    await tester.tap(find.text('가로 고정'));
    await tester.pumpAndSettle();
    expect(controller.settings.orientationLock,'landscape');
    expect(controller.settings.autoRotate,isFalse);

    await tester.tap(find.text('현재 방향 고정'));
    await tester.pumpAndSettle();
    expect(controller.settings.orientationLock,'locked');

    await tester.tap(find.text('자동 회전'));
    await tester.pumpAndSettle();
    expect(controller.settings.orientationLock,'auto');
    expect(controller.settings.autoRotate,isTrue);

    expect(saved,['portrait','landscape','locked','auto']);
    expect(calls,[
      {'method':'setOrientationMode','args':{'mode':'portrait'}},
      {'method':'setOrientationMode','args':{'mode':'landscape'}},
      {'method':'setOrientationMode','args':{'mode':'locked'}},
      {'method':'setOrientationMode','args':{'mode':'auto'}},
    ]);

    // Verify foldable posture change invokes orientation sync for folded(portrait) <-> unfolded(landscape)
    // and also re-syncs when both profiles are auto.
    calls.clear();
    controller.settingsForPosture(FoldPosture.folded).orientationLock='portrait';
    controller.settingsForPosture(FoldPosture.unfolded).orientationLock='landscape';
    controller.handlePostureState(
      FoldablePostureState.classify(windowWidthDp:740,windowHeightDp:840,hasFoldingFeature:true,foldingState:'flat'),
      immediate:true,
    );
    controller.handlePostureState(
      FoldablePostureState.classify(windowWidthDp:360,windowHeightDp:820),
      immediate:true,
    );
    expect(controller.settings.orientationLock,'portrait');
    await tester.pump();
    expect(calls,[
      {'method':'setOrientationMode','args':{'mode':'landscape'}},
      {'method':'setOrientationMode','args':{'mode':'portrait'}},
    ]);

    calls.clear();
    controller.settingsForPosture(FoldPosture.folded).orientationLock='auto';
    controller.settingsForPosture(FoldPosture.unfolded).orientationLock='auto';
    controller.handlePostureState(
      FoldablePostureState.classify(windowWidthDp:740,windowHeightDp:840,hasFoldingFeature:true,foldingState:'flat'),
      immediate:true,
    );
    controller.handlePostureState(
      FoldablePostureState.classify(windowWidthDp:360,windowHeightDp:820),
      immediate:true,
    );
    await tester.pump();
    expect(calls,[
      {'method':'setOrientationMode','args':{'mode':'auto'}},
      {'method':'setOrientationMode','args':{'mode':'auto'}},
    ]);
  });
  test('folder and root settings share only their scope; theme stays global and reset is local',(){
    final a=Book(id:'a',title:'A',kind:'txt',folder:['만화','작품']);
    final a2=Book(id:'a2',title:'A2',kind:'txt',folder:['만화','작품']);
    final b=Book(id:'b',title:'B',kind:'txt',folder:['다른']);
    final root=Book(id:'root',title:'Root',kind:'txt');
    final s=ReaderSettings();
    expect(ReaderSettings.scopeKey(a),'f:["만화","작품"]');
    expect(ReaderSettings.scopeKey(root),'b:root');
    for(final (key,value) in <(String,dynamic)>[('direction','rtl'),('transition','slide'),('font',25),('spread','double'),('coverSingle',true)]){s.setBookSetting(a,key,value);}
    expect(s.effectiveFor(a2).direction,'rtl');expect(s.effectiveFor(a2).transition,'slide');expect(s.effectiveFor(a2).font,25);expect(s.effectiveFor(a2).spread,'double');expect(s.effectiveFor(a2).coverSingle,isTrue);
    expect(s.effectiveFor(b).direction,'ltr');expect(s.effectiveFor(b).coverSingle,isFalse);expect(s.spread,'auto');expect(s.coverSingle,isFalse);
    s.setBookSetting(root,'spread','single');expect(s.effectiveFor(b).spread,'auto');
    s.theme='dark';expect(s.effectiveFor(a).theme,'dark');expect(s.effectiveFor(b).theme,'dark');
    final round=ReaderSettings.fromJson(s.toJson());expect(round.effectiveFor(a2).font,25);expect(round.effectiveFor(a2).coverSingle,isTrue);expect(round.effectiveFor(root).spread,'single');
    round.clearBookOverride(a);expect(round.effectiveFor(a2).direction,'ltr');expect(round.effectiveFor(a2).coverSingle,isFalse);expect(round.effectiveFor(root).spread,'single');expect(round.theme,'dark');
    final bad=ReaderSettings.fromJson({'folderSettings':{'b:x':{'theme':'dark','fit':'width','font':100,'line':9,'spread':'invalid','orientationLock':'portrait','coverSingle':'nope'}}});
    expect(bad.folderSettings['b:x'],{'font':32.0,'orientationLock':'portrait'});
  });
  testWidgets('reader settings shows folder scope and reset action',(tester)async{
    final controller=AppController(local);
    const book=Book(id:'a',title:'작품',kind:'txt',folder:['만화','작품']);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(child:ReadingSettings(controller:controller,book:book)))));
    expect(find.text('이 폴더 전용 설정 · 작품'),findsOneWidget);
    expect(find.text('첫 페이지 보기'),findsOneWidget);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton,'전역 기본값으로 되돌리기')).onPressed,isNull);
    controller.settings.setBookSetting(book,'direction','rtl');
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(child:ReadingSettings(controller:controller,book:book)))));
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton,'전역 기본값으로 되돌리기')).onPressed,isNotNull);
    await tester.tap(find.widgetWithText(TextButton,'전역 기본값으로 되돌리기'));await tester.pump();
    expect(controller.settings.hasOverride(book),isFalse);
  });
  testWidgets('reader shiftSpread aligns spreads persists soloPages and folder coverSingle overrides scope',(tester)async{
    Map<String,dynamic>? savedProgress;Map<String,dynamic>? savedSettings;
    final recorder=ui.PictureRecorder();ui.Canvas(recorder).drawColor(Colors.blue,ui.BlendMode.src);
    final picture=recorder.endRecording();
    final portrait=await tester.runAsync(()async{
      final image=await picture.toImage(100,200);
      final data=await image.toByteData(format:ui.ImageByteFormat.png);
      image.dispose();picture.dispose();return data!.buffer.asUint8List();
    });
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
      if(r.url.path=='/api/settings'&&r.method=='PUT'){savedSettings=jsonDecode(r.body);return http.Response('{}',200);}
      if(r.url.path=='/api/books/comic1'&&r.method=='GET')return http.Response(jsonEncode({'kind':'folder','folder':['만화','시리즈'],'pages':List.generate(5,(i)=>{'name':'$i.png','kind':'image'})}),200,headers:{'content-type':'application/json; charset=utf-8'});
      if(r.method=='PUT'){savedProgress=jsonDecode(r.body);return http.Response('{}',200);}
      return http.Response.bytes(portrait!,200);
    }));
    final app=AppController(local)..repository=repo..settings=ReaderSettings(spread:'double');
    const book1=Book(id:'comic1',title:'1화',kind:'folder',folder:['만화','시리즈']);
    const book2=Book(id:'comic2',title:'2화',kind:'folder',folder:['만화','시리즈']);
    const other=Book(id:'other',title:'외전',kind:'folder',folder:['소설']);
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:book1)));
    Future<void> ready()async{for(var i=0;i<10;i++){await tester.pump();await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));}await tester.pumpAndSettle();}
    await ready();
    await tester.tapAt(const Offset(400,300));await tester.pump();
    expect(find.text('1–2 / 5쪽'),findsOneWidget);
    await tester.tap(find.text('짝 맞추기'));await ready();
    expect(find.text('2–3 / 5쪽'),findsOneWidget);
    expect(savedProgress!['position']['soloPages'],[0]);
    await tester.tapAt(const Offset(100,300));await ready();
    expect(find.text('1 / 5쪽'),findsOneWidget);
    await tester.tap(find.text('짝 맞추기'));await ready();
    expect(find.text('1–2 / 5쪽'),findsOneWidget);
    expect(savedProgress!['position'].containsKey('soloPages'),isFalse);
    await tester.tap(find.text('읽기 설정'));await tester.pumpAndSettle();
    final coverOption=find.text('첫 페이지 1쪽만 (표지)').last;
    await tester.scrollUntilVisible(coverOption,200,scrollable:find.byType(Scrollable).last);
    await tester.tap(coverOption);await ready();
    expect(app.settings.coverSingle,isFalse);
    expect(app.settings.effectiveFor(book2).coverSingle,isTrue);
    expect(app.settings.effectiveFor(other).coverSingle,isFalse);
    expect(ReaderSettings.fromJson(savedSettings!).effectiveFor(book2).coverSingle,isTrue);
    Navigator.of(tester.element(find.text('이 폴더 전용 설정 · 시리즈'))).pop();
    await ready();
    expect(find.text('1 / 5쪽'),findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('reader bottom spread toggle saves folder override without changing global',(tester)async{
    Map<String,dynamic>? savedSettings;
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
      if(r.url.path=='/api/settings'&&r.method=='PUT'){savedSettings=jsonDecode(r.body);return http.Response('{}',200);}
      if(r.url.path.startsWith('/api/books/')&&!r.url.path.contains('/pages/')&&r.method=='GET')return http.Response(jsonEncode({'kind':'txt','pages':[{'name':'a.txt','kind':'text'}]}),200);
      if(r.method=='PUT')return http.Response('{}',200);
      return http.Response('hello',200);
    }));
    final app=AppController(local)..repository=repo..settings=ReaderSettings(spread:'auto');
    const a=Book(id:'a1',title:'1화',kind:'txt',folder:['만화','A']);
    const b=Book(id:'b1',title:'1화',kind:'txt',folder:['소설','B']);
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:a)));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(400,300));await tester.pump();
    await tester.tap(find.text('자동 배치'));await tester.pumpAndSettle();
    expect(app.settings.spread,'auto');
    expect(app.settings.effectiveFor(a).spread,'single');
    expect(app.settings.effectiveFor(b).spread,'auto');
    expect(ReaderSettings.fromJson(savedSettings!).effectiveFor(a).spread,'single');
    await tester.pumpWidget(const SizedBox());
  });
  test('HTTP login cookie books manifest encoded progress reset offline logout',()async{
    final requests=<http.Request>[];final saved=<List<String>>[];var offline=false;
    final repo=ServerLibraryRepository('https://example.test/',persistCookies:(s)async{saved.add(s);},client:MockClient((r)async{
      requests.add(r);if(offline)throw const SocketException('offline');
      if(r.url.path.endsWith('/login'))return http.Response('{}',200,headers:{'set-cookie':'sid=abc; Path=/; HttpOnly'});
      expect(r.headers['cookie'],'sid=abc');
      if(r.url.path.endsWith('/books'))return http.Response(jsonEncode([const Book(id:'a/b 한',title:'책',kind:'txt').toJson()]),200,headers:{'content-type':'application/json; charset=utf-8'});
      if(r.method=='GET')return http.Response('{"kind":"txt","pages":[{"name":"a.txt","kind":"text"}]}',200);
      return http.Response('{}',200);
    }));
    await repo.login('reader','password',true);expect((await repo.books()).single.title,'책');
    expect((await repo.manifest('a/b 한')).pages.single.kind,'text');
    await repo.saveProgress('a/b 한',{'item':2},.5);
    expect(requests.last.url.toString(),contains('a%2Fb%20%ED%95%9C/progress'));
    expect(jsonDecode(requests.last.body)['fraction'],.5);
    await repo.resetProgress(['a/b 한']);expect(requests.last.url.path,'/api/progress/reset');
    offline=true;await repo.logout(all:true);expect(await repo.cookies.loadForRequest(repo.uri('/books')),isEmpty);expect(saved.last,isEmpty);
  });
  test('local CBZ root images CP949 scan progress backup restore removal',()async{
    final tmp=await Directory.systemTemp.createTemp('kame-test-');addTearDown(()=>tmp.delete(recursive:true));
    final root=await Directory('${tmp.path}/internal-hash').create();
    await File('${root.path}/1.png').writeAsBytes([1,2,3]);
    final archive=Archive()..addFile(ArchiveFile('10.jpg',1,[10]))..addFile(ArchiveFile('2.jpg',1,[2]));
    await File('${root.path}/책.cbz').writeAsBytes(ZipEncoder().encode(archive));
    final texts=await Directory('${root.path}/소설').create();await File('${texts.path}/한글.txt').writeAsBytes([0xc7,0xd1,0xb1,0xdb]);
    await local.addSource(LocalFolderSource(id:'src',name:'내 만화',path:root.path));await local.scan();
    final books=await local.books();expect(books.length,3);
    final folder=books.singleWhere((b)=>b.kind=='folder');expect(folder.title,'내 만화');expect(folder.folder,isEmpty);
    final cbz=books.singleWhere((b)=>b.kind=='archive');expect((await local.manifest(cbz.id)).pages.first.name,'2.jpg');expect(await local.page(cbz.id,0),[2]);
    final txt=books.singleWhere((b)=>b.kind=='txt');expect(decodeBookText(await local.page(txt.id,0)),'한글');
    await local.saveProgress(txt.id,{'item':0,'offset':.4},.4);
    final backup=await local.backupProgress();await local.resetProgress([txt.id]);await local.restoreProgress(backup);
    expect((await local.manifest(txt.id)).position['offset'],.4);
    await local.removeSource('src');
    expect(await local.books(),isEmpty);
    expect(await local.db.query('covers'),isEmpty);
    expect(await local.db.query('scan_cache'),isEmpty);
    // Reading progress is preserved in SQLite so reconnecting restores position.
    final prRows=await local.db.query('progress',where:'id=?',whereArgs:[txt.id]);
    expect(prRows.length,1);
    expect(jsonDecode(prRows.first['position'] as String)['offset'],.4);
    await local.addSource(LocalFolderSource(id:'src',name:'내 만화',path:root.path));await local.scan();
    expect((await local.manifest(txt.id)).position['offset'],.4);
  });
  test('local scan removes disappeared files and hides disconnected sources while preserving reconnect progress',()async{
    final tmp=await Directory.systemTemp.createTemp('kame-scan-del-');addTearDown(()=>tmp.delete(recursive:true));
    final online=await Directory('${tmp.path}/online').create();
    final keep=File('${online.path}/keep.txt')..writeAsStringSync('keep');
    final gone=File('${online.path}/gone.txt')..writeAsStringSync('gone');
    final offline=await Directory('${tmp.path}/offline').create();
    await File('${offline.path}/off.txt').writeAsString('off');
    await local.addSource(LocalFolderSource(id:'on',name:'on',path:online.path));
    await local.addSource(LocalFolderSource(id:'off',name:'off',path:offline.path));
    await local.scan();
    var all=await local.books();expect(all.length,3);
    final goneBook=all.singleWhere((b)=>b.title=='gone');
    final offBook=all.singleWhere((b)=>b.title=='off');
    await local.saveProgress(goneBook.id,{'item':0,'offset':.5},.5);
    await local.saveProgress(offBook.id,{'item':0,'offset':.3},.3);
    // Legacy unavailable row from older app versions is immediately hidden and purged on scan.
    await local.db.insert('books',{'id':'legacy_dead','value':jsonEncode(const Book(id:'legacy_dead',title:'유령',kind:'txt',available:false).toJson()),'path':'/missing','pages':'[]','source':'removed_src'});
    expect((await local.books()).any((b)=>b.id=='legacy_dead'),isFalse);
    await gone.delete();
    final unmounted=await offline.rename('${tmp.path}/offline-unmounted');
    await expectLater(local.scan(),throwsStateError);
    all=await local.books();
    expect(all.any((b)=>b.id==goneBook.id),isFalse);
    expect(all.any((b)=>b.title=='keep'&&b.available),isTrue);
    expect(all.any((b)=>b.id==offBook.id),isFalse);
    expect(await local.db.query('books',where:'id=?',whereArgs:['legacy_dead']),isEmpty);
    expect(await local.db.query('progress',where:'id=?',whereArgs:[goneBook.id]),isEmpty);
    // Reconnecting the offline folder restores the book with its preserved reading progress.
    await unmounted.rename('${tmp.path}/offline');
    await local.scan();
    all=await local.books();
    expect(all.any((b)=>b.id==offBook.id),isTrue);
    expect((await local.manifest(offBook.id)).position['offset'],.3);
    expect(await keep.exists(),isTrue);
  });
  test('AppController.scan isolates SAF refresh failure and hides disconnected source books',()async{
    final tmp=await Directory.systemTemp.createTemp('kame-saf-fail-');addTearDown(()=>tmp.delete(recursive:true));
    final okDir=await Directory('${tmp.path}/ok').create();
    final staleDir=await Directory('${tmp.path}/stale').create();
    await File('${okDir.path}/a.txt').writeAsString('ok');
    await File('${staleDir.path}/b.txt').writeAsString('stale');
    await local.addSource(LocalFolderSource(id:'ok',name:'정상 폴더',path:okDir.path));
    await local.addSource(LocalFolderSource(id:'stale',name:'끊긴 폴더',path:staleDir.path,uri:'content://broken'));
    await local.scan();
    expect((await local.books()).length,2);
    final app=AppController(local,folders:_FailingRefreshFolders({'stale'}));
    await app.useLocal();
    await expectLater(app.scan(),throwsStateError);
    expect(app.books.map((b)=>b.title).toList(),['a']);
    expect((await local.books()).map((b)=>b.title).toList(),['a']);
  });
  test('local scan cache hits unchanged files and invalidates on modification or source rename',()async{
    final tmp=await Directory.systemTemp.createTemp('kame-scan-cache-');addTearDown(()=>tmp.delete(recursive:true));
    final root=await Directory('${tmp.path}/lib').create();
    final series=await Directory('${root.path}/Comic').create();
    await File('${series.path}/1.png').writeAsBytes([1,2,3]);
    final archive1=Archive()..addFile(ArchiveFile('10.jpg',1,[10]))..addFile(ArchiveFile('2.jpg',1,[2]));
    final cbzFile=File('${series.path}/ep1.cbz');
    await cbzFile.writeAsBytes(ZipEncoder().encode(archive1));
    await File('${root.path}/novel.txt').writeAsString('v1');
    await local.addSource(LocalFolderSource(id:'s1',name:'내 서재',path:root.path));
    await local.scan();
    var all=await local.books();expect(all.length,3);
    final cbz1=all.singleWhere((b)=>b.kind=='archive');
    final txt1=all.singleWhere((b)=>b.kind=='txt');
    final dir1=all.singleWhere((b)=>b.kind=='folder');
    expect(await local.cover(cbz1.id),[2]);
    expect((await local.db.query('scan_cache')).length,3);

    // Warm rescan keeps identical IDs and covers, and regenerates missing cover without re-hashing.
    await local.db.delete('covers',where:'id=?',whereArgs:[cbz1.id]);
    await local.scan();
    expect(await local.cover(cbz1.id),[2]);
    expect((await local.books()).singleWhere((b)=>b.kind=='archive').id,cbz1.id);

    // Source rename refreshes book folders through source_sig invalidation.
    await local.addSource(LocalFolderSource(id:'s1',name:'새 이름',path:root.path));
    await local.scan();
    expect((await local.books()).singleWhere((b)=>b.kind=='archive').folder,['새 이름','Comic']);

    // In-place CBZ/TXT/folder modification invalidates cache and updates IDs/pages/covers cleanly.
    final archive2=Archive()..addFile(ArchiveFile('1.jpg',1,[99]))..addFile(ArchiveFile('2.jpg',1,[2]));
    await cbzFile.writeAsBytes(ZipEncoder().encode(archive2));
    await File('${root.path}/novel.txt').writeAsString('version-two');
    await File('${series.path}/2.png').writeAsBytes([4,5,6]);
    await local.scan();
    all=await local.books();expect(all.length,3);
    final cbz2=all.singleWhere((b)=>b.kind=='archive');
    final txt2=all.singleWhere((b)=>b.kind=='txt');
    expect(cbz2.id,isNot(cbz1.id));
    expect(txt2.id,isNot(txt1.id));
    expect(await local.cover(cbz2.id),[99]);
    expect(await local.page(cbz2.id,0),[99]);
    expect((await local.manifest(dir1.id)).pages.map((p)=>p.name).toList(),['1.png','2.png']);
    expect((await local.db.query('scan_cache')).length,3);

    // Deleting TXT cleans both books and scan_cache.
    await File('${root.path}/novel.txt').delete();
    await local.scan();
    expect((await local.books()).length,2);
    expect((await local.db.query('scan_cache')).length,2);
  });
  test('managed cleanup removes copies only and controller preserves progress',()async{
    final tmp=await Directory.systemTemp.createTemp('kame-cleanup-');
    final previous=PathProviderPlatform.instance;
    PathProviderPlatform.instance=_TestPaths('${tmp.path}/support');
    addTearDown(()async{PathProviderPlatform.instance=previous;await tmp.delete(recursive:true);});
    final app=AppController(local);
    for(final path in ['support/imports/book','files/libraries/book','external','support/imports-neighbor/book']){
      final dir=await Directory('${tmp.path}/$path').create(recursive:true);
      await File('${dir.path}/book.txt').writeAsString('읽던 책');
      final source=LocalFolderSource(id:path,name:path,path:dir.path);
      await local.addSource(source);await local.scan();
      final book=(await local.books()).firstWhere((b)=>b.available);
      await local.saveProgress(book.id,{'offset':.4},.4);
      await app.removeLocalSource(source);
      expect(await dir.exists(),!['support/imports/book','files/libraries/book'].contains(path));
      expect((await local.books()).any((b)=>b.id==book.id),isFalse);
      final saved=await local.db.query('progress',where:'id=?',whereArgs:[book.id]);
      expect(saved.length,1);
      expect(jsonDecode(saved.first['position'] as String)['offset'],.4);
    }
  });
  for(final long in [false,true]){
    testWidgets('TXT slider enabled=$long seeks text page and persists', (tester)async{
      Map<String,dynamic>? saved;
      final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
        if((r.url.path=='/api/books/txt'||r.url.path=='/api/books/images'))return http.Response(jsonEncode({'kind':'txt','pages':[{'name':'book.txt','kind':'text'}]}),200);
        if(r.method=='PUT'){saved=jsonDecode(r.body);return http.Response('{}',200);}
        return http.Response(long?List.filled(500,'A reading line.\n').join():'short',200);
      }));
      final app=AppController(local)..repository=repo..settings=ReaderSettings(spread:'single');
      await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:const Book(id:'txt',title:'TXT',kind:'txt'))));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(400,300));await tester.pump();
      var slider=tester.widget<Slider>(find.byType(Slider));
      expect(slider.onChanged!=null,long);
      if(long){
        slider.onChanged!(1);await tester.pump();
        slider.onChangeEnd!(1);await tester.pumpAndSettle();
        expect(find.textContaining('· 2/'),findsOneWidget);
        expect(saved!['position']['offset'],greaterThan(0));
      }
      expect(tester.takeException(),isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for(final reducedMotion in [false,true]){
    testWidgets('single swipe turns once with none/reducedMotion=$reducedMotion',(tester)async{
      final recorder=ui.PictureRecorder();ui.Canvas(recorder).drawColor(Colors.blue,ui.BlendMode.src);
      final picture=recorder.endRecording();
      final bytes=await tester.runAsync(()async{
        final image=await picture.toImage(100,200);
        final data=await image.toByteData(format:ui.ImageByteFormat.png);
        image.dispose();picture.dispose();return data!.buffer.asUint8List();
      });
      final wide=await tester.runAsync(()async{
        final recorder=ui.PictureRecorder();ui.Canvas(recorder).drawColor(Colors.blue,ui.BlendMode.src);
        final picture=recorder.endRecording();final image=await picture.toImage(400,100);
        final data=await image.toByteData(format:ui.ImageByteFormat.png);
        image.dispose();picture.dispose();return data!.buffer.asUint8List();
      });
      final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
        if(r.url.path=='/api/books/images')return http.Response(jsonEncode({'kind':'folder','pages':List.generate(4,(i)=>{'name':'$i.png','kind':'image'})}),200);
        if(r.method=='PUT')return http.Response('{}',200);
        return http.Response.bytes(r.url.path.endsWith('/3')?wide!:bytes!,200);
      }));
      final app=AppController(local)..repository=repo..settings=ReaderSettings(spread:'double',transition:reducedMotion?'slide':'none');
      await tester.pumpWidget(MaterialApp(theme:kameTheme(false),builder:(context,child)=>MediaQuery(data:MediaQuery.of(context).copyWith(disableAnimations:reducedMotion),child:child!),home:ReaderScreen(controller:app,book:const Book(id:'images',title:'Images',kind:'folder'))));
      Future<void> ready()async{for(var i=0;i<10;i++){await tester.pump();await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));}await tester.pumpAndSettle();}
      await ready();
      await tester.tapAt(const Offset(400,300));await tester.pump();
      expect(find.text('1–2 / 4쪽'),findsOneWidget);
      final surface=find.byWidgetPredicate((w)=>w is GestureDetector&&w.onHorizontalDragUpdate!=null);
      await tester.drag(surface,const Offset(-300,0));await ready();
      expect(find.text('3 / 4쪽'),findsOneWidget);
      await tester.drag(surface,const Offset(300,0));await ready();
      expect(find.text('1–2 / 4쪽'),findsOneWidget);
      // Let each update finish loading: the old immediate settle could turn
      // again on the next pixel of this same gesture.
      final gesture=await tester.startGesture(const Offset(600,300));
      for(var i=0;i<6;i++){
        await gesture.moveBy(const Offset(-50,0));await ready();
        expect(find.text('1–2 / 4쪽'),findsOneWidget);
      }
      await gesture.up();await ready();
      expect(find.text('3 / 4쪽'),findsOneWidget);
      expect(tester.takeException(),isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for(final mode in ['slide','curl']){
    testWidgets('$mode portrait spread to wide and back uses outgoing dimensions',(tester)async{
      Future<List<int>> png(int width,int height)async{
        final recorder=ui.PictureRecorder();ui.Canvas(recorder).drawColor(Colors.blue,ui.BlendMode.src);
        final picture=recorder.endRecording();final image=await picture.toImage(width,height);
        final bytes=await image.toByteData(format:ui.ImageByteFormat.png);image.dispose();picture.dispose();return bytes!.buffer.asUint8List();
      }
      final portrait=await tester.runAsync(()=>png(100,200));final wide=await tester.runAsync(()=>png(400,100));
      final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
        if((r.url.path=='/api/books/txt'||r.url.path=='/api/books/images'))return http.Response(jsonEncode({'kind':'folder','pages':List.generate(3,(i)=>{'name':'$i.png','kind':'image'})}),200);
        if(r.method=='PUT')return http.Response('{}',200);
        return http.Response.bytes(r.url.path.endsWith('/2')?wide!:portrait!,200);
      }));
      final app=AppController(local)..repository=repo..settings=ReaderSettings(spread:'double',transition:mode);
      await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:const Book(id:'images',title:'Images',kind:'folder'))));
      Future<void> ready()async{for(var i=0;i<10;i++){await tester.pump();await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:30)));}await tester.pumpAndSettle();}
      await ready();
      for(final x in [600.0,200.0]){
        await tester.tapAt(Offset(x,300));
        for(var i=0;i<4;i++){await tester.pump();await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:30)));}
        await tester.pump(const Duration(milliseconds:100));expect(tester.takeException(),isNull);
        expect(find.byType(Transform),findsWidgets);
        await ready();
        await tester.tapAt(const Offset(400,300));await tester.pump();
        expect(find.text(x==600?'3 / 3쪽':'1–2 / 3쪽'),findsOneWidget);
        await tester.tapAt(const Offset(400,300));await tester.pump();
      }
      await tester.tapAt(const Offset(400,300));await tester.pump();
      expect(find.text('1–2 / 3쪽'),findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for(final dark in [false,true]){
    testWidgets('mode selection validation local dark=$dark',(tester)async{
      final app=AppController(local);
      await tester.pumpWidget(MaterialApp(theme:kameTheme(dark),home:ModeSelectScreen(controller:app)));
      expect(Theme.of(tester.element(find.byType(ModeSelectScreen))).brightness,dark?Brightness.dark:Brightness.light);
      await tester.tap(find.text('Kame 웹서버 연결'));await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first,'invalid');await tester.tap(find.text('서버 확인'));await tester.pumpAndSettle();
      expect(find.textContaining('http:// 또는 https://'),findsOneWidget);
      await tester.runAsync(()async{await tester.tap(find.textContaining('기기 내부 폴더'));await Future<void>.delayed(const Duration(milliseconds:150));});await tester.pumpAndSettle();expect(app.mode,LibraryMode.local);
    });
  }
  testWidgets('Home ordering unavailable search wide narrow scaled layout',(tester)async{
    final app=AppController(local)..mode=LibraryMode.local..repository=local;
    app.books=[const Book(id:'old',title:'1화',kind:'txt',fraction:.2,updated:1),const Book(id:'new',title:'2화',kind:'txt',fraction:.4,updated:9),const Book(id:'offline',title:'10화',kind:'txt',available:false)];
    await tester.runAsync(()async{await Future.wait(app.books.map(app.loadCover));});
    Future<void> show(Size size,double scale)async{
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(MaterialApp(theme:kameTheme(false),builder:(c,w)=>MediaQuery(data:MediaQuery.of(c).copyWith(textScaler:TextScaler.linear(scale)),child:w!),home:HomeShell(controller:app)));await tester.pumpAndSettle();
    }
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await show(const Size(1100,1000),1);
    expect(tester.getTopLeft(find.text('1화').last).dx,lessThan(tester.getTopLeft(find.text('2화').last).dx));
    expect(find.text('연결 확인'),findsOneWidget);await tester.tap(find.text('10화').last);await tester.pump();expect(find.text('저장소 연결을 확인해 주세요'),findsOneWidget);
    await tester.tap(find.textContaining('읽는 중').first);await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('2화').last).dx,lessThan(tester.getTopLeft(find.text('1화').last).dx));
    await tester.enterText(find.byType(TextField),'1화');await tester.pumpAndSettle();expect(find.text('2화'),findsNothing);
    await tester.enterText(find.byType(TextField),'');await tester.pumpAndSettle();
    await show(const Size(360,800),1.5);expect(tester.takeException(),isNull);
  });
  test('scroll transition normalizes and serializes globally and per folder',(){
    final s=ReaderSettings.fromJson({'transition':'scroll','folderSettings':{'f:["웹툰"]':{'transition':'scroll'}}});
    expect(s.transition,'scroll');
    final b=const Book(id:'w1',title:'1화',kind:'folder',folder:['웹툰']);
    expect(s.effectiveFor(b).transition,'scroll');
    expect(ReaderSettings.fromJson(s.toJson()).effectiveFor(b).transition,'scroll');
  });
  testWidgets('scroll mode TXT seeks percentage, saves progress, and toggles chrome',(tester)async{
    Map<String,dynamic>? savedProgress;
    final txtBytes=utf8.encode(List.filled(180,'한국어 웹소설 세로 스크롤 테스트 문장입니다.\n').join());
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
      if(r.url.path=='/api/books/txt_scroll')return http.Response(jsonEncode({'kind':'txt','pages':[{'name':'novel.txt','kind':'text'}]}),200);
      if(r.method=='PUT'){savedProgress=jsonDecode(r.body);return http.Response('{}',200);}
      return http.Response.bytes(txtBytes,200);
    }));
    final app=AppController(local)..repository=repo..settings=ReaderSettings(transition:'scroll',spread:'double');
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:const Book(id:'txt_scroll',title:'소설',kind:'txt'))));
    await tester.pumpAndSettle();
    expect(find.byType(SingleChildScrollView),findsOneWidget);
    await tester.drag(find.byType(SingleChildScrollView),const Offset(0,-600));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(400,300));await tester.pump();
    expect(find.text('페이지로 보기'),findsOneWidget);
    expect(find.text('두쪽 보기'),findsNothing);
    expect(find.text('짝 맞추기'),findsNothing);
    final slider=tester.widget<Slider>(find.byType(Slider));
    expect(slider.max,1000.0);
    slider.onChanged!(500);await tester.pump();
    slider.onChangeEnd!(500);await tester.pumpAndSettle();
    expect(find.text('50%'),findsOneWidget);
    expect(savedProgress!['fraction'],closeTo(0.5,0.05));
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('scroll mode images stack vertically, show next chapter card, and switch back to paged',(tester)async{
    Map<String,dynamic>? savedSettings;
    final recorder=ui.PictureRecorder();ui.Canvas(recorder).drawColor(Colors.blue,ui.BlendMode.src);
    final picture=recorder.endRecording();
    final bytes=await tester.runAsync(()async{
      final image=await picture.toImage(200,500);
      final data=await image.toByteData(format:ui.ImageByteFormat.png);
      image.dispose();picture.dispose();return data!.buffer.asUint8List();
    });
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
      if(r.url.path=='/api/settings'&&r.method=='PUT'){savedSettings=jsonDecode(r.body);return http.Response('{}',200);}
      if(r.url.path=='/api/books/wt1')return http.Response.bytes(utf8.encode(jsonEncode({'kind':'folder','folder':['웹툰'],'pages':List.generate(4,(i)=>{'name':'$i.png','kind':'image'})})),200,headers:{'content-type':'application/json; charset=utf-8'});
      if(r.url.path=='/api/books/wt2')return http.Response.bytes(utf8.encode(jsonEncode({'kind':'folder','folder':['웹툰'],'pages':List.generate(2,(i)=>{'name':'$i.png','kind':'image'})})),200,headers:{'content-type':'application/json; charset=utf-8'});
      if(r.method=='PUT')return http.Response('{}',200);
      return http.Response.bytes(bytes!,200);
    }));
    const wt1=Book(id:'wt1',title:'1화',kind:'folder',folder:['웹툰']);
    const wt2=Book(id:'wt2',title:'2화',kind:'folder',folder:['웹툰']);
    final app=AppController(local)..repository=repo..books=[wt1,wt2]..settings=ReaderSettings(transition:'curl',spread:'double');
    app.settings.setBookSetting(wt1,'transition','scroll');
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:wt1)));
    Future<void> ready()async{for(var i=0;i<10;i++){await tester.pump();await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:25)));}await tester.pumpAndSettle();}
    await ready();
    expect(find.byType(CustomScrollView),findsOneWidget);
    await tester.tapAt(const Offset(400,300));await tester.pump();
    expect(find.text('1 / 4쪽'),findsOneWidget);
    expect(find.text('페이지로 보기'),findsOneWidget);
    await tester.tap(find.text('페이지로 보기'));await ready();
    expect(app.settings.effectiveFor(wt1).transition,'curl');
    expect(ReaderSettings.fromJson(savedSettings!).effectiveFor(wt1).transition,'curl');
    expect(find.byType(CustomScrollView),findsNothing);
    expect(find.text('짝 맞추기'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  test('alwaysShowChrome normalizes and serializes globally and per folder',(){
    final s=ReaderSettings.fromJson({'alwaysShowChrome':true,'folderSettings':{'f:["웹툰"]':{'alwaysShowChrome':false},'b:bad':{'alwaysShowChrome':'yes'}}});
    expect(s.alwaysShowChrome,isTrue);
    final b=const Book(id:'w1',title:'1화',kind:'folder',folder:['웹툰']);
    final other=const Book(id:'o1',title:'외전',kind:'txt');
    expect(s.effectiveFor(b).alwaysShowChrome,isFalse);
    expect(s.effectiveFor(other).alwaysShowChrome,isTrue);
    expect(s.folderSettings['b:bad'],isNull);
    expect(ReaderSettings.fromJson(s.toJson()).alwaysShowChrome,isTrue);
    expect(ReaderSettings.fromJson(s.toJson()).effectiveFor(b).alwaysShowChrome,isFalse);
  });
  testWidgets('alwaysShowChrome pins bars without overlapping viewport and toggles back to tap mode',(tester)async{
    Map<String,dynamic>? savedSettings;
    final recorder=ui.PictureRecorder();ui.Canvas(recorder).drawColor(Colors.blue,ui.BlendMode.src);
    final picture=recorder.endRecording();
    final bytes=await tester.runAsync(()async{
      final image=await picture.toImage(120,240);
      final data=await image.toByteData(format:ui.ImageByteFormat.png);
      image.dispose();picture.dispose();return data!.buffer.asUint8List();
    });
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
      if(r.url.path=='/api/settings'&&r.method=='PUT'){savedSettings=jsonDecode(r.body);return http.Response('{}',200);}
      if(r.url.path=='/api/books/pin1')return http.Response(jsonEncode({'kind':'folder','folder':['만화','고정'],'pages':List.generate(3,(i)=>{'name':'$i.png','kind':'image'})}),200,headers:{'content-type':'application/json; charset=utf-8'});
      if(r.method=='PUT')return http.Response('{}',200);
      return http.Response.bytes(bytes!,200);
    }));
    const book=Book(id:'pin1',title:'고정 테스트',kind:'folder',folder:['만화','고정']);
    final app=AppController(local)..repository=repo..settings=ReaderSettings(alwaysShowChrome:true,spread:'double',transition:'curl');
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:book)));
    Future<void> ready()async{for(var i=0;i<10;i++){await tester.pump();await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));}await tester.pumpAndSettle();}
    await ready();
    expect(find.text('‹ 서재'),findsOneWidget);
    expect(find.text('1–2 / 3쪽'),findsOneWidget);
    final vpBox=find.byType(LayoutBuilder).last;
    expect(tester.getBottomRight(find.text('‹ 서재')).dy,lessThanOrEqualTo(tester.getTopLeft(vpBox).dy));
    expect(tester.getBottomRight(vpBox).dy,lessThanOrEqualTo(tester.getTopLeft(find.byType(Slider)).dy));
    await tester.tapAt(const Offset(400,300));await tester.pump(const Duration(seconds:4));
    expect(find.text('‹ 서재'),findsOneWidget);
    expect(find.text('1–2 / 3쪽'),findsOneWidget);
    await tester.tap(find.text('읽기 설정'));await tester.pumpAndSettle();
    final tapMode=find.text('터치 시 표시').last;
    await tester.scrollUntilVisible(tapMode,200,scrollable:find.byType(Scrollable).last);
    await tester.tap(tapMode);await ready();
    expect(app.settings.effectiveFor(book).alwaysShowChrome,isFalse);
    expect(ReaderSettings.fromJson(savedSettings!).effectiveFor(book).alwaysShowChrome,isFalse);
    Navigator.of(tester.element(find.text('이 폴더 전용 설정 · 고정'))).pop();
    await ready();
    await tester.pump(const Duration(seconds:4));
    expect(find.text('‹ 서재'),findsNothing);
    await tester.tapAt(const Offset(400,300));await tester.pump();
    expect(find.text('‹ 서재'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('alwaysShowChrome pins bars cleanly in scroll mode',(tester)async{
    final txtBytes=utf8.encode(List.filled(80,'세로 스크롤 상시 네비바 테스트 문장입니다.\n').join());
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
      if(r.url.path=='/api/books/txt_pin')return http.Response(jsonEncode({'kind':'txt','pages':[{'name':'novel.txt','kind':'text'}]}),200);
      if(r.method=='PUT')return http.Response('{}',200);
      return http.Response.bytes(txtBytes,200);
    }));
    final app=AppController(local)..repository=repo..settings=ReaderSettings(transition:'scroll',alwaysShowChrome:true);
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:const Book(id:'txt_pin',title:'스크롤 고정',kind:'txt'))));
    await tester.pumpAndSettle();
    expect(find.text('‹ 서재'),findsOneWidget);
    expect(find.text('페이지로 보기'),findsOneWidget);
    final vpBox=find.byType(LayoutBuilder).last;
    expect(tester.getBottomRight(find.text('‹ 서재')).dy,lessThanOrEqualTo(tester.getTopLeft(vpBox).dy));
    expect(tester.getBottomRight(vpBox).dy,lessThanOrEqualTo(tester.getTopLeft(find.byType(Slider)).dy));
    await tester.tapAt(const Offset(400,300));await tester.pump(const Duration(seconds:4));
    expect(find.text('‹ 서재'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('SettingsScreen opens open-source license page with Kame and native notices',(tester)async{
    final app=AppController(local)..mode=LibraryMode.local;
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:Scaffold(body:SettingsScreen(controller:app))));
    await tester.pumpAndSettle();
    final btn=find.text('오픈소스 라이선스 보기');
    await tester.scrollUntilVisible(btn,250,scrollable:find.byType(Scrollable).first);
    await tester.ensureVisible(btn);
    await tester.pumpAndSettle();
    expect(find.text('앱 정보 · 오픈소스 라이선스'),findsOneWidget);
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(find.text('Kame'),findsWidgets);
    expect(find.text('androidx.window:window'),findsWidgets);
    await tester.scrollUntilVisible(
      find.text('com.hierynomus:smbj'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('com.hierynomus:smbj'),findsWidgets);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  test('computeFinishedView only includes 100% finished folders and finished root books',(){
    const books=[
      Book(id:'d1',title:'1화',kind:'archive',folder:['만화','드래곤볼'],finished:true,fraction:1),
      Book(id:'d2',title:'2화',kind:'archive',folder:['만화','드래곤볼'],finished:false,fraction:0.5),
      Book(id:'s2',title:'2화',kind:'archive',folder:['만화','슬램덩크'],finished:true,fraction:1),
      Book(id:'s1',title:'1화',kind:'archive',folder:['만화','슬램덩크'],finished:true,fraction:1),
      Book(id:'r1',title:'단편',kind:'txt',folder:[],finished:true,fraction:1),
      Book(id:'r2',title:'미완단편',kind:'txt',folder:[],finished:false,fraction:0.2),
    ];
    final all=computeFinishedView(books);
    expect(all.folders.map((g)=>g.name).toList(),['슬램덩크']);
    expect(all.folders.first.parentLabel,'만화');
    expect(all.folders.first.coverBook.id,'s1');
    expect(all.rootBooks.map((b)=>b.id).toList(),['r1']);
    final filtered=computeFinishedView(books,'1화');
    expect(filtered.folders.map((g)=>g.name).toList(),['슬램덩크']);
    expect(filtered.rootBooks,isEmpty);
    expect(computeFinishedView(books,'드래곤볼').folders,isEmpty);
  });
  testWidgets('HomeShell finished tab shows only 100% completed folders and opens folder chapters',(tester)async{
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async=>http.Response('{}',404)));
    final app=AppController(local)
      ..mode=LibraryMode.server
      ..repository=repo
      ..me={'username':'admin','admin':false}
      ..books=[
        const Book(id:'d1',title:'드래곤볼 1화',kind:'txt',folder:['만화','드래곤볼'],finished:true,fraction:1),
        const Book(id:'d2',title:'드래곤볼 2화',kind:'txt',folder:['만화','드래곤볼'],finished:false,fraction:0.3),
        const Book(id:'s1',title:'슬램덩크 1화',kind:'txt',folder:['만화','슬램덩크'],finished:true,fraction:1),
        const Book(id:'s2',title:'슬램덩크 2화',kind:'txt',folder:['만화','슬램덩크'],finished:true,fraction:1),
        const Book(id:'r1',title:'단편',kind:'txt',folder:[],finished:true,fraction:1),
      ];
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:HomeShell(controller:app)));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.check_circle_outline_rounded));
    await tester.pumpAndSettle();
    expect(find.text('◫ 슬램덩크'),findsOneWidget);
    expect(find.text('완독 · 2'),findsOneWidget);
    expect(find.text('만화 · 2개 파일 · 100% 완독'),findsOneWidget);
    expect(find.text('◫ 드래곤볼'),findsNothing);
    expect(find.text('드래곤볼 1화'),findsNothing);
    expect(find.text('단편'),findsWidgets);
    await tester.tap(find.text('◫ 슬램덩크'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ActionChip,'슬램덩크'),findsOneWidget);
    expect(find.text('슬램덩크 1화'),findsWidgets);
    expect(find.text('슬램덩크 2화'),findsWidgets);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  for(final dir in ['ltr','rtl']){
    testWidgets('slide transition matches reading direction and tap side ($dir)',(tester)async{
      final bytes=await tester.runAsync(()async{
        final recorder=ui.PictureRecorder();ui.Canvas(recorder).drawColor(Colors.indigo,ui.BlendMode.src);
        final picture=recorder.endRecording();final image=await picture.toImage(200,200);
        final data=await image.toByteData(format:ui.ImageByteFormat.png);image.dispose();picture.dispose();return data!.buffer.asUint8List();
      });
      final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
        if(r.url.path=='/api/books/slide_dir')return http.Response(jsonEncode({'kind':'folder','pages':List.generate(5,(i)=>{'name':'$i.png','kind':'image'})}),200);
        if(r.method=='PUT')return http.Response('{}',200);
        return http.Response.bytes(bytes!,200);
      }));
      final app=AppController(local)..repository=repo..settings=ReaderSettings(spread:'single',transition:'slide',direction:dir);
      await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:const Book(id:'slide_dir',title:'Slide',kind:'folder'))));
      Future<void> ready()async{for(var i=0;i<8;i++){await tester.pump();await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));}await tester.pumpAndSettle();}
      await ready();
      // Next page tap: right side for LTR (outgoing moves left, incoming enters from right);
      // left side for RTL (outgoing moves right, incoming enters from left).
      final nextTap=dir=='ltr'?const Offset(620,300):const Offset(180,300);
      final prevTap=dir=='ltr'?const Offset(180,300):const Offset(620,300);
      await tester.tapAt(nextTap);
      await tester.pump();
      await tester.pump(const Duration(milliseconds:80));
      var transforms=tester.widgetList<Transform>(find.byType(Transform)).map((t)=>t.transform.storage[12]).where((dx)=>dx.abs()>1.0).toList();
      expect(transforms.length,2);
      if(dir=='ltr'){
        expect(transforms[0],lessThan(0));
        expect(transforms[1],greaterThan(0));
      }else{
        expect(transforms[0],greaterThan(0));
        expect(transforms[1],lessThan(0));
      }
      await ready();
      await tester.tapAt(const Offset(400,300));await tester.pump();
      expect(find.text('2 / 5쪽'),findsOneWidget);
      await tester.tapAt(const Offset(400,300));await tester.pump();
      // Previous page tap moves in the opposite direction.
      await tester.tapAt(prevTap);
      await tester.pump();
      await tester.pump(const Duration(milliseconds:80));
      transforms=tester.widgetList<Transform>(find.byType(Transform)).map((t)=>t.transform.storage[12]).where((dx)=>dx.abs()>1.0).toList();
      expect(transforms.length,2);
      if(dir=='ltr'){
        expect(transforms[0],greaterThan(0));
        expect(transforms[1],lessThan(0));
      }else{
        expect(transforms[0],lessThan(0));
        expect(transforms[1],greaterThan(0));
      }
      await ready();
      expect(tester.takeException(),isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('spread curl avoids Opacity saveLayer and BoxShadow blur across both flip phases',(tester)async{
    final portrait=await tester.runAsync(()async{
      final recorder=ui.PictureRecorder();ui.Canvas(recorder).drawColor(Colors.teal,ui.BlendMode.src);
      final picture=recorder.endRecording();final image=await picture.toImage(100,200);
      final data=await image.toByteData(format:ui.ImageByteFormat.png);image.dispose();picture.dispose();return data!.buffer.asUint8List();
    });
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
      if(r.url.path=='/api/books/curl_opt')return http.Response(jsonEncode({'kind':'folder','pages':List.generate(4,(i)=>{'name':'$i.png','kind':'image'})}),200);
      if(r.method=='PUT')return http.Response('{}',200);
      return http.Response.bytes(portrait!,200);
    }));
    final app=AppController(local)..repository=repo..settings=ReaderSettings(spread:'double',transition:'curl',direction:'rtl');
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:const Book(id:'curl_opt',title:'Curl',kind:'folder'))));
    Future<void> ready()async{for(var i=0;i<8;i++){await tester.pump();await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));}await tester.pumpAndSettle();}
    await ready();
    await tester.tapAt(const Offset(200,300));
    await tester.pump();
    for(final ms in [60,100]){
      await tester.pump(Duration(milliseconds:ms));
      expect(find.byType(Transform),findsWidgets);
      expect(find.byType(RepaintBoundary),findsWidgets);
      expect(find.byType(Opacity),findsNothing);
      final shadowed=tester.widgetList<DecoratedBox>(find.byType(DecoratedBox)).where((d){
        final dec=d.decoration;
        return dec is BoxDecoration&&dec.boxShadow!=null&&dec.boxShadow!.isNotEmpty;
      });
      expect(shadowed,isEmpty);
    }
    await ready();
    await tester.tapAt(const Offset(400,300));await tester.pump();
    expect(find.text('3–4 / 4쪽'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('rapid page taps interrupt active animation cleanly and adjacent pages prefetch',(tester)async{
    final fetched=<int>{};
    Map<String,dynamic>? savedProgress;
    final bytes=await tester.runAsync(()async{
      final recorder=ui.PictureRecorder();ui.Canvas(recorder).drawColor(Colors.blueGrey,ui.BlendMode.src);
      final picture=recorder.endRecording();final image=await picture.toImage(200,200);
      final data=await image.toByteData(format:ui.ImageByteFormat.png);image.dispose();picture.dispose();return data!.buffer.asUint8List();
    });
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
      if(r.url.path=='/api/books/fast_tap')return http.Response(jsonEncode({'kind':'folder','pages':List.generate(6,(i)=>{'name':'$i.png','kind':'image'})}),200);
      if(r.method=='PUT'){savedProgress=jsonDecode(r.body);return http.Response('{}',200);}
      final idx=int.tryParse(r.url.path.split('/').last);
      if(idx!=null)fetched.add(idx);
      return http.Response.bytes(bytes!,200);
    }));
    final app=AppController(local)..repository=repo..settings=ReaderSettings(spread:'single',transition:'slide',direction:'ltr');
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:const Book(id:'fast_tap',title:'Fast',kind:'folder'))));
    Future<void> ready()async{for(var i=0;i<8;i++){await tester.pump();await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));}await tester.pumpAndSettle();}
    await ready();
    expect(fetched.containsAll([0,1,2]),isTrue);
    // Tap 3 times rapidly (every 40ms) while each 210ms animation is still mid-flight.
    for(var i=0;i<3;i++){
      await tester.tapAt(const Offset(620,300));
      await tester.pump();
      await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:15)));
      await tester.pump(const Duration(milliseconds:40));
    }
    await ready();
    await tester.pump(const Duration(milliseconds:450));
    await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));
    await tester.tapAt(const Offset(400,300));await tester.pump();
    expect(find.text('4 / 6쪽'),findsOneWidget);
    expect(savedProgress!['position']['item'],3);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  test('epub parser extracts EPUB 3 cover, Nav TOC, Korean text, inline illustration, and enforces DRM rule',()async{
    final png=base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=');
    Archive buildEpub(Map<String,List<int>> entries){
      final a=Archive();
      entries.forEach((k,v)=>a.addFile(ArchiveFile(k,v.length,v)));
      return a;
    }
    final good=buildEpub({
      'mimetype':utf8.encode('application/epub+zip'),
      'META-INF/container.xml':utf8.encode('<?xml version="1.0"?><container version="1.0"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'),
      'META-INF/encryption.xml':utf8.encode('<encryption><EncryptedData><EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/></EncryptedData></encryption>'),
      'OEBPS/content.opf':utf8.encode('<?xml version="1.0" encoding="utf-8"?><package version="3.0"><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="cov" href="images/cover.png" media-type="image/png" properties="cover-image"/><item id="covdoc" href="cover.xhtml" media-type="application/xhtml+xml"/><item id="c1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/><item id="ill" href="images/ill.png" media-type="image/png"/></manifest><spine><itemref idref="covdoc"/><itemref idref="c1"/></spine></package>'),
      'OEBPS/nav.xhtml':utf8.encode('<html><body><nav epub:type="toc"><ol><li><a href="text/ch1.xhtml">제1장 서막</a></li></ol></nav></body></html>'),
      'OEBPS/cover.xhtml':utf8.encode('<html><body><img src="images/cover.png"/></body></html>'),
      'OEBPS/images/cover.png':png,
      'OEBPS/images/ill.png':png,
      'OEBPS/text/ch1.xhtml':utf8.encode('<html><body><h1>제1장</h1><p>첫 번째 <ruby>한국어<rt>루비</rt></ruby> 문단 &amp; 기호</p><img src="../images/ill.png"/><p>삽화 뒤 문단</p></body></html>'),
    });
    final parsed=parseEpubArchive(good);
    expect(parsed.map((p)=>(p.name,p.kind)).toList(),[
      ('표지','image'),
      ('제1장 서막 (1)','text'),
      ('제1장 서막 · 삽화','image'),
      ('제1장 서막 (2)','text'),
    ]);
    final drm=buildEpub({
      'META-INF/encryption.xml':utf8.encode('<encryption><EncryptedData><EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/></EncryptedData></encryption>'),
      'OEBPS/ch1.xhtml':utf8.encode('<html><body>secret</body></html>'),
    });
    expect(()=>parseEpubArchive(drm),throwsA(isA<StateError>().having((e)=>e.message,'message',contains('DRM'))));
  });
  test('local library scans EPUB with cover, scan_cache hit, on-demand pages, and DRM rejection',()async{
    final dir=await Directory.systemTemp.createTemp('kame_epub_');
    addTearDown(()=>dir.delete(recursive:true));
    final png=base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=');
    Future<void> writeZip(String filePath,Map<String,List<int>> entries)async{
      final a=Archive();
      entries.forEach((k,v)=>a.addFile(ArchiveFile(k,v.length,v)));
      await File(filePath).writeAsBytes(ZipEncoder().encode(a));
    }
    await writeZip('${dir.path}/novel.epub',{
      'mimetype':utf8.encode('application/epub+zip'),
      'META-INF/container.xml':utf8.encode('<container><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>'),
      'OEBPS/content.opf':utf8.encode('<package><metadata><meta name="cover" content="cov"/></metadata><manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item id="cov" href="cover.png" media-type="image/png"/><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/><item id="ill" href="ill.png" media-type="image/png"/></manifest><spine toc="ncx"><itemref idref="c1"/></spine></package>'),
      'OEBPS/toc.ncx':utf8.encode('<ncx><navMap><navPoint><navLabel><text>1화 시작</text></navLabel><content src="ch1.xhtml"/></navPoint></navMap></ncx>'),
      'OEBPS/cover.png':png,
      'OEBPS/ill.png':png,
      'OEBPS/ch1.xhtml':utf8.encode('<html><body><p>본문 앞부분</p><img src="ill.png"/><p>본문 뒷부분</p></body></html>'),
    });
    await local.addSource(LocalFolderSource(id:'epub_src',name:'전자책',path:dir.path));
    await local.scan();
    final books=await local.books();
    expect(books.length,1);
    expect(books.first.kind,'epub');
    expect(books.first.title,'novel');
    expect(await local.cover(books.first.id),png);
    final m=await local.manifest(books.first.id);
    expect(m.pages.map((p)=>(p.name,p.kind)).toList(),[
      ('표지','image'),
      ('1화 시작 (1)','text'),
      ('1화 시작 · 삽화','image'),
      ('1화 시작 (2)','text'),
    ]);
    expect(await local.page(books.first.id,0),png);
    expect(utf8.decode(await local.page(books.first.id,1)),'본문 앞부분');
    expect(await local.page(books.first.id,2),png);
    expect(utf8.decode(await local.page(books.first.id,3)),'본문 뒷부분');
    // Second scan hits scan_cache cleanly and keeps same ID and cover.
    await local.scan();
    expect((await local.books()).first.id,books.first.id);
    // Add DRM-protected EPUB -> throws error mentioning DRM while keeping valid EPUB.
    await writeZip('${dir.path}/drm.epub',{
      'META-INF/encryption.xml':utf8.encode('<encryption><EncryptedData><EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/></EncryptedData></encryption>'),
      'OEBPS/ch1.xhtml':utf8.encode('<html><body>locked</body></html>'),
    });
    await expectLater(local.scan(),throwsA(isA<StateError>().having((e)=>e.message,'message',contains('DRM'))));
    expect((await local.books()).any((b)=>b.id==books.first.id),isTrue);
  });
  testWidgets('reader opens mixed EPUB book and server cover guard skips text-only EPUB covers',(tester)async{
    final png=await tester.runAsync(()async{
      final recorder=ui.PictureRecorder();ui.Canvas(recorder).drawColor(Colors.teal,ui.BlendMode.src);
      final picture=recorder.endRecording();final image=await picture.toImage(120,180);
      final data=await image.toByteData(format:ui.ImageByteFormat.png);image.dispose();picture.dispose();return data!.buffer.asUint8List();
    });
    final repo=ServerLibraryRepository('https://reader.test',client:MockClient((r)async{
      if(r.url.path=='/api/books/epub_mix'){
        return http.Response.bytes(utf8.encode(jsonEncode({'kind':'epub','pages':[
          {'name':'표지','kind':'image'},
          {'name':'제1장','kind':'text'},
        ]})),200);
      }
      if(r.url.path=='/api/books/epub_mix/pages/0')return http.Response.bytes(png!,200);
      if(r.url.path=='/api/books/epub_mix/pages/1')return http.Response.bytes(utf8.encode('이펍 첫 번째 장 본문입니다.'),200);
      if(r.url.path=='/api/books/epub_textonly/pages/0')return http.Response.bytes(utf8.encode('표지 없는 순수 텍스트 이펍'),200);
      if(r.method=='PUT')return http.Response('{}',200);
      return http.Response('{}',404);
    }));
    final app=AppController(local)..mode=LibraryMode.server..repository=repo..settings=ReaderSettings(spread:'single',transition:'none',direction:'ltr');
    // Server cover guard: image cover passes, text-only cover returns null.
    expect(await app.loadCover(const Book(id:'epub_mix',title:'Mix',kind:'epub')),isNotNull);
    expect(await app.loadCover(const Book(id:'epub_textonly',title:'Plain',kind:'epub')),isNull);
    // Open mixed EPUB in ReaderScreen and turn from cover image -> chapter text.
    await tester.pumpWidget(MaterialApp(theme:kameTheme(false),home:ReaderScreen(controller:app,book:const Book(id:'epub_mix',title:'Mix',kind:'epub'))));
    Future<void> ready()async{for(var i=0;i<8;i++){await tester.pump();await tester.runAsync(()=>Future<void>.delayed(const Duration(milliseconds:20)));}await tester.pumpAndSettle();}
    await ready();
    await tester.tapAt(const Offset(560,300));
    await ready();
    expect(find.textContaining('이펍 첫 번째 장 본문입니다.'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  test('import file extension filter accepts epub/cbz/images and rejects unsupported files', () {
    for (final name in [
      'book.epub',
      'BOOK.EPUB',
      'comic.cbz',
      'pack.zip',
      'doc.pdf',
      'novel.txt',
      'p1.jpg',
      'p2.jpeg',
      'p3.png',
      'p4.webp',
      'p5.gif',
      'p6.bmp',
      '미래의_곁_AI와_인간_4컷만화.epub',
    ]) {
      expect(isSupportedImportFileName(name), isTrue, reason: name);
    }
    for (final name in ['readme', 'setup.exe', 'notes.docx', 'video.mp4', '']) {
      expect(isSupportedImportFileName(name), isFalse, reason: name);
    }
  });
  test('foldable hybrid classification prioritizes WindowSizeClass over physical FoldingFeature in split-screen', () {
    final unfoldedFlat = FoldablePostureState.classify(
      windowWidthDp: 720,
      windowHeightDp: 840,
      hasFoldingFeature: true,
      foldingState: 'flat',
      foldingOrientation: 'vertical',
    );
    expect(unfoldedFlat.effectivePosture, FoldPosture.unfolded);
    expect(unfoldedFlat.windowSizeClass, WindowWidthClass.medium);
    expect(unfoldedFlat.narrowMultiWindowOverride, isFalse);

    final tabletop = FoldablePostureState.classify(
      windowWidthDp: 740,
      windowHeightDp: 820,
      hasFoldingFeature: true,
      foldingState: 'half_opened',
      foldingOrientation: 'horizontal',
    );
    expect(tabletop.effectivePosture, FoldPosture.unfolded);
    expect(tabletop.statusLabel(), contains('반접힘'));

    // Split-screen on physically unfolded foldable: narrow width (< 600dp) MUST win.
    final splitScreen = FoldablePostureState.classify(
      windowWidthDp: 380,
      windowHeightDp: 840,
      hasFoldingFeature: true,
      foldingState: 'flat',
      isInMultiWindow: true,
    );
    expect(splitScreen.effectivePosture, FoldPosture.folded);
    expect(splitScreen.windowSizeClass, WindowWidthClass.compact);
    expect(splitScreen.narrowMultiWindowOverride, isTrue);
    expect(splitScreen.statusLabel(), contains('분할 화면 보호'));

    // Cover screen (folded).
    final cover = FoldablePostureState.classify(
      windowWidthDp: 360,
      windowHeightDp: 820,
      hasFoldingFeature: false,
    );
    expect(cover.effectivePosture, FoldPosture.folded);
    expect(cover.narrowMultiWindowOverride, isFalse);

    // Standard bar phone in landscape (~800x360dp) must stay folded.
    final barLandscape = FoldablePostureState.classify(
      windowWidthDp: 800,
      windowHeightDp: 360,
      hasFoldingFeature: false,
    );
    expect(barLandscape.effectivePosture, FoldPosture.folded);

    // Wide inner screen / tablet (>=600w & >=500h) without explicit hinge feature.
    final tablet = FoldablePostureState.classify(
      windowWidthDp: 840,
      windowHeightDp: 700,
      hasFoldingFeature: false,
    );
    expect(tablet.effectivePosture, FoldPosture.unfolded);
    expect(tablet.windowSizeClass, WindowWidthClass.expanded);
  });

  test('foldable profiles stay cached in memory with zero disk I/O during transitions and persist across restart', () async {
    final countingLocal = _CountingLocalRepository(local.db);
    final fakeFoldable = _FakeFoldablePosture(
      FoldablePostureState.classify(windowWidthDp: 360, windowHeightDp: 820),
    );
    addTearDown(fakeFoldable.dispose);

    final controller = AppController(
      countingLocal,
      foldable: fakeFoldable,
      postureDebounce: Duration.zero,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.useLocal();

    // Save folded profile.
    controller.settings
      ..spread = 'single'
      ..transition = 'scroll'
      ..font = 17;
    await controller.saveSettings();

    // Switch to unfolded and save a separate unfolded profile.
    final unfoldedState = FoldablePostureState.classify(
      windowWidthDp: 740,
      windowHeightDp: 840,
      hasFoldingFeature: true,
      foldingState: 'flat',
    );
    fakeFoldable.emit(unfoldedState);
    await Future<void>.delayed(Duration.zero);
    expect(controller.activePosture, FoldPosture.unfolded);
    controller.settings
      ..spread = 'double'
      ..transition = 'curl'
      ..font = 22;
    await controller.saveSettings();

    // Reset DB counters and perform repeated posture switches: must be 0 disk I/O.
    countingLocal.resetCounts();
    final foldedState = FoldablePostureState.classify(
      windowWidthDp: 360,
      windowHeightDp: 820,
    );
    final splitState = FoldablePostureState.classify(
      windowWidthDp: 380,
      windowHeightDp: 840,
      hasFoldingFeature: true,
      foldingState: 'flat',
      isInMultiWindow: true,
    );
    for (var i = 0; i < 4; i++) {
      fakeFoldable.emit(foldedState);
      await Future<void>.delayed(Duration.zero);
      expect(controller.settings.spread, 'single');
      expect(controller.settings.transition, 'scroll');
      expect(controller.settings.font, 17);

      fakeFoldable.emit(unfoldedState);
      await Future<void>.delayed(Duration.zero);
      expect(controller.settings.spread, 'double');
      expect(controller.settings.transition, 'curl');
      expect(controller.settings.font, 22);

      fakeFoldable.emit(splitState);
      await Future<void>.delayed(Duration.zero);
      expect(controller.activePosture, FoldPosture.folded);
      expect(controller.settings.spread, 'single');
    }
    expect(countingLocal.getCount, 0);
    expect(countingLocal.setCount, 0);

    // Cold restart with a fresh AppController against the same DB restores both profiles.
    final fakeFoldable2 = _FakeFoldablePosture(unfoldedState);
    addTearDown(fakeFoldable2.dispose);
    final restarted = AppController(
      countingLocal,
      foldable: fakeFoldable2,
      postureDebounce: Duration.zero,
    );
    addTearDown(restarted.dispose);
    await restarted.initialize();
    expect(restarted.activePosture, FoldPosture.unfolded);
    expect(restarted.settings.spread, 'double');
    expect(restarted.settings.transition, 'curl');
    expect(restarted.settings.font, 22);
    expect(restarted.settingsForPosture(FoldPosture.folded).spread, 'single');
    expect(restarted.settingsForPosture(FoldPosture.folded).transition, 'scroll');
    expect(restarted.settingsForPosture(FoldPosture.folded).font, 17);
  });

  test('rapid fold/unfold bursts are debounced to prevent UI flicker', () async {
    final fakeFoldable = _FakeFoldablePosture(
      FoldablePostureState.classify(windowWidthDp: 360, windowHeightDp: 820),
    );
    addTearDown(fakeFoldable.dispose);

    final controller = AppController(
      local,
      foldable: fakeFoldable,
      postureDebounce: const Duration(milliseconds: 60),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    var notifications = 0;
    controller.addListener(() => notifications++);

    final folded = FoldablePostureState.classify(
      windowWidthDp: 360,
      windowHeightDp: 820,
    );
    final unfolded = FoldablePostureState.classify(
      windowWidthDp: 740,
      windowHeightDp: 840,
      hasFoldingFeature: true,
      foldingState: 'flat',
    );

    // Rapid oscillation ending on unfolded -> only 1 settled notification.
    fakeFoldable.emit(unfolded);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    fakeFoldable.emit(folded);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    fakeFoldable.emit(unfolded);
    expect(notifications, 0);
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(notifications, 1);
    expect(controller.activePosture, FoldPosture.unfolded);

    // Rapid flicker away and back to unfolded -> 0 notifications.
    notifications = 0;
    fakeFoldable.emit(folded);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    fakeFoldable.emit(unfolded);
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(notifications, 0);
    expect(controller.activePosture, FoldPosture.unfolded);
  });

  testWidgets('SettingsScreen edits folded and unfolded tabs independently, copies profile, and toggles switch', (tester) async {
    final fakeFoldable = _FakeFoldablePosture(
      FoldablePostureState.classify(windowWidthDp: 360, windowHeightDp: 820),
    );
    addTearDown(fakeFoldable.dispose);

    final app = AppController(
      local,
      foldable: fakeFoldable,
      postureDebounce: Duration.zero,
    )..mode = LibraryMode.local;
    addTearDown(app.dispose);
    app.handlePostureState(
      FoldablePostureState.classify(windowWidthDp: 360, windowHeightDp: 820),
      immediate: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: kameTheme(false),
        home: Scaffold(body: SettingsScreen(controller: app)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('폴더블 화면별 설정'), findsOneWidget);
    expect(find.text('현재: 접힘 · 360dp'), findsOneWidget);
    expect(
      tester.widget<Switch>(find.byKey(const ValueKey('foldable-profiles-switch'))).value,
      isTrue,
    );

    // Switch editor tab to unfolded without changing physical posture.
    await tester.tap(find.byKey(const ValueKey('foldable-tab-unfolded')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('두쪽 보기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('두쪽 보기'));
    await tester.pumpAndSettle();
    expect(app.settingsForPosture(FoldPosture.unfolded).spread, 'double');
    expect(app.settingsForPosture(FoldPosture.folded).spread, 'auto');

    // Copy unfolded profile to folded profile.
    await tester.ensureVisible(find.byKey(const ValueKey('foldable-copy-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('foldable-copy-button')));
    await tester.pumpAndSettle();
    expect(app.settingsForPosture(FoldPosture.folded).spread, 'double');

    // Turn off split profiles -> tabs hide.
    await tester.ensureVisible(find.byKey(const ValueKey('foldable-profiles-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('foldable-profiles-switch')));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(app.foldableProfilesEnabled, isFalse);
    expect(find.byKey(const ValueKey('foldable-tab-unfolded')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ReaderScreen live-switches between folded single-page, unfolded double-page, and narrow split-screen', (tester) async {
    Future<List<int>> makePortraitPng() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 120, 220),
        Paint()..color = const Color(0xFF3A78E8),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(120, 220);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      return data!.buffer.asUint8List();
    }

    final pngBytes = await tester.runAsync(makePortraitPng);
    final repo = ServerLibraryRepository(
      'https://reader.test',
      client: MockClient((r) async {
        if (r.url.path == '/api/books/fold_comic' && r.method == 'GET') {
          return http.Response(
            jsonEncode({
              'kind': 'folder',
              'folder': ['만화', '폴더블'],
              'pages': List.generate(
                4,
                (i) => {'name': '${i + 1}.png', 'kind': 'image'},
              ),
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (r.url.path.contains('/pages/')) {
          return http.Response.bytes(pngBytes!, 200);
        }
        return http.Response('{}', 200);
      }),
    );

    final fakeFoldable = _FakeFoldablePosture(
      FoldablePostureState.classify(windowWidthDp: 360, windowHeightDp: 820),
    );
    addTearDown(fakeFoldable.dispose);

    final app = AppController(
      local,
      foldable: fakeFoldable,
      postureDebounce: Duration.zero,
    )..repository = repo;
    addTearDown(app.dispose);
    app.settingsForPosture(FoldPosture.folded)
      ..spread = 'single'
      ..alwaysShowChrome = true;
    app.settingsForPosture(FoldPosture.unfolded)
      ..spread = 'double'
      ..alwaysShowChrome = true;
    app.handlePostureState(
      FoldablePostureState.classify(windowWidthDp: 360, windowHeightDp: 820),
      immediate: true,
    );

    const book = Book(
      id: 'fold_comic',
      title: '1화',
      kind: 'folder',
      folder: ['만화', '폴더블'],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: kameTheme(false),
        home: ReaderScreen(controller: app, book: book),
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    // Folded -> single-page spread.
    expect(find.text('1 / 4쪽'), findsOneWidget);

    // Unfold -> live switch to double-page spread.
    app.handlePostureState(
      FoldablePostureState.classify(
        windowWidthDp: 740,
        windowHeightDp: 840,
        hasFoldingFeature: true,
        foldingState: 'flat',
      ),
      immediate: true,
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('1–2 / 4쪽'), findsOneWidget);

    // Open reader settings sheet while unfolded, then enter narrow split-screen -> sheet & reader stay safe.
    await tester.tap(find.text('읽기 설정'));
    await tester.pumpAndSettle();
    expect(find.textContaining('펼침'), findsWidgets);

    app.handlePostureState(
      FoldablePostureState.classify(
        windowWidthDp: 380,
        windowHeightDp: 840,
        hasFoldingFeature: true,
        foldingState: 'flat',
        isInMultiWindow: true,
      ),
      immediate: true,
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('분할 화면 보호'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('1 / 4쪽'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final dir in ['rtl', 'ltr']) {
    testWidgets('spread curl keeps single-leaf spine flip when adjacent spreads differ in dimensions and asymmetric widths ($dir)', (tester) async {
      Future<List<int>> png(int width, int height, Color color) async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(color, ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(width, height);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        picture.dispose();
        return data!.buffer.asUint8List();
      }

      // Adjacent spreads deliberately differ in both aspect ratio (>2px rendered size diff)
      // and left/right page widths within the same spread (like real manga scans).
      final pages = [
        await tester.runAsync(() => png(100, 200, Colors.red)),
        await tester.runAsync(() => png(124, 200, Colors.orange)),
        await tester.runAsync(() => png(148, 200, Colors.green)),
        await tester.runAsync(() => png(156, 200, Colors.blue)),
      ];
      final repo = ServerLibraryRepository(
        'https://reader.test',
        client: MockClient((r) async {
          if (r.url.path == '/api/books/diff_spread') {
            return http.Response(
              jsonEncode({
                'kind': 'folder',
                'pages': List.generate(4, (i) => {'name': '$i.png', 'kind': 'image'}),
              }),
              200,
            );
          }
          if (r.method == 'PUT') return http.Response('{}', 200);
          final idx = int.parse(r.url.path.split('/').last);
          return http.Response.bytes(pages[idx]!, 200);
        }),
      );
      final app = AppController(local)
        ..repository = repo
        ..settings = ReaderSettings(spread: 'double', transition: 'curl', direction: dir);
      await tester.pumpWidget(
        MaterialApp(
          theme: kameTheme(false),
          home: ReaderScreen(
            controller: app,
            book: const Book(id: 'diff_spread', title: 'Diff', kind: 'folder'),
          ),
        ),
      );
      Future<void> ready() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump();
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        }
        await tester.pumpAndSettle();
      }

      await ready();

      // Interactive drag forward (L->R for RTL, R->L for LTR) must flip ONLY one page at the center spine.
      final gesture = await tester.startGesture(const Offset(400, 300));
      await gesture.moveBy(Offset(dir == 'rtl' ? 30 : -30, 0));
      await tester.pump();
      await gesture.moveBy(Offset(dir == 'rtl' ? 90 : -90, 0));
      for (var i = 0; i < 6; i++) {
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      await tester.pump();
      final leafFinder = find.byKey(const ValueKey('spread-curl-leaf'));
      expect(leafFinder, findsOneWidget);
      expect(find.byKey(const ValueKey('single-curl-leaf')), findsNothing);
      final leafTransform = tester.widget<Transform>(leafFinder);
      // RTL lifts left page around its right (spine) edge; LTR lifts right page around its left (spine) edge.
      expect(
        leafTransform.alignment,
        dir == 'rtl' ? Alignment.centerRight : Alignment.centerLeft,
      );
      final leafSize = tester.getSize(leafFinder);
      // Leaf width must be strictly a single page (less than 60% of 800px viewport), never the full spread.
      expect(leafSize.width, lessThan(480));
      expect(find.byType(Opacity), findsNothing);

      // Drag past halfway into Phase 2: still single-leaf spread curl, now hinged on the opposite side of the spine.
      await gesture.moveBy(Offset(dir == 'rtl' ? 180 : -180, 0));
      await tester.pump();
      expect(leafFinder, findsOneWidget);
      expect(find.byKey(const ValueKey('single-curl-leaf')), findsNothing);
      final phase2Transform = tester.widget<Transform>(leafFinder);
      expect(
        phase2Transform.alignment,
        dir == 'rtl' ? Alignment.centerLeft : Alignment.centerRight,
      );

      await gesture.up();
      await ready();
      await tester.tapAt(const Offset(400, 300));
      await tester.pump();
      expect(find.text('3–4 / 4쪽'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('spread curl uses single-leaf spine flip for 2-column TXT and 2-page to wide transitions', (tester) async {
    Future<List<int>> png(int width, int height) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.teal, ui.BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      return data!.buffer.asUint8List();
    }

    // 1) 2-column TXT spread
    final txtRepo = ServerLibraryRepository(
      'https://reader.test',
      client: MockClient((r) async {
        if (r.url.path == '/api/books/txt_spread') {
          return http.Response(
            jsonEncode({'kind': 'txt', 'pages': [{'name': 'novel.txt', 'kind': 'text'}]}),
            200,
          );
        }
        if (r.method == 'PUT') return http.Response('{}', 200);
        return http.Response.bytes(utf8.encode(List.filled(600, '한글 소설 두쪽 보기 테스트 문장입니다.\n').join()), 200);
      }),
    );
    final txtApp = AppController(local)
      ..repository = txtRepo
      ..settings = ReaderSettings(spread: 'double', transition: 'curl', direction: 'ltr');
    await tester.pumpWidget(
      MaterialApp(
        theme: kameTheme(false),
        home: ReaderScreen(
          controller: txtApp,
          book: const Book(id: 'txt_spread', title: 'Novel', kind: 'txt'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(650, 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(const ValueKey('spread-curl-leaf')), findsOneWidget);
    expect(find.byKey(const ValueKey('single-curl-leaf')), findsNothing);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());

    // 2) 2 portrait pages -> 1 wide double-page splash -> back
    final portrait = await tester.runAsync(() => png(100, 200));
    final wideImg = await tester.runAsync(() => png(400, 120));
    final imgRepo = ServerLibraryRepository(
      'https://reader.test',
      client: MockClient((r) async {
        if (r.url.path == '/api/books/wide_mix') {
          return http.Response(
            jsonEncode({
              'kind': 'folder',
              'pages': List.generate(3, (i) => {'name': '$i.png', 'kind': 'image'}),
            }),
            200,
          );
        }
        if (r.method == 'PUT') return http.Response('{}', 200);
        return http.Response.bytes(r.url.path.endsWith('/2') ? wideImg! : portrait!, 200);
      }),
    );
    final imgApp = AppController(local)
      ..repository = imgRepo
      ..settings = ReaderSettings(spread: 'double', transition: 'curl', direction: 'ltr');
    await tester.pumpWidget(
      MaterialApp(
        theme: kameTheme(false),
        home: ReaderScreen(
          controller: imgApp,
          book: const Book(id: 'wide_mix', title: 'Mix', kind: 'folder'),
        ),
      ),
    );
    Future<void> ready() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      await tester.pumpAndSettle();
    }

    await ready();
    await tester.tapAt(const Offset(650, 300));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('spread-curl-leaf')), findsOneWidget);
    expect(find.byKey(const ValueKey('single-curl-leaf')), findsNothing);
    await ready();

    // Wide splash back to 2 portrait pages also flips at the center spine.
    await tester.tapAt(const Offset(150, 300));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('spread-curl-leaf')), findsOneWidget);
    expect(find.byKey(const ValueKey('single-curl-leaf')), findsNothing);
    await ready();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

class _FakeFoldablePosture implements FoldablePostureAccess {
  FoldablePostureState _current;
  final StreamController<FoldablePostureState> _controller =
      StreamController<FoldablePostureState>.broadcast();

  _FakeFoldablePosture(this._current);

  void emit(FoldablePostureState next) {
    _current = next;
    if (!_controller.isClosed) {
      _controller.add(next);
    }
  }

  Future<void> dispose() => _controller.close();

  @override
  Future<FoldablePostureState?> currentState() async => _current;

  @override
  Stream<FoldablePostureState> get changes => _controller.stream;
}

class _CountingLocalRepository extends LocalLibraryRepository {
  int getCount = 0;
  int setCount = 0;

  _CountingLocalRepository(super.db);

  void resetCounts() {
    getCount = 0;
    setCount = 0;
  }

  @override
  Future<dynamic> getValue(String key) {
    getCount++;
    return super.getValue(key);
  }

  @override
  Future<void> setValue(String key, dynamic value) {
    setCount++;
    return super.setValue(key, value);
  }
}

class _TestPaths extends PathProviderPlatform {
  final String support;
  _TestPaths(this.support);
  @override Future<String?> getApplicationSupportPath()async=>support;
}

class _FakeSmb implements LocalSmbAccess {
  final Directory root;
  int probes=0, listings=0, connections=0;
  _FakeSmb(this.root);
  @override Future<void> probe(String host,int port)async{probes++;}
  @override Future<List<String>> listShares({required String host,required int port,required String username,required String password})async{listings++;return ['Books'];}
  @override Future<LocalFolderSource> connect({required String host,required int port,required String username,required String password,required String share,required String subpath,required String name})async{
    connections++;
    final dir=await Directory('${root.path}/files/libraries/smb_fake').create(recursive:true);
    await File('${dir.path}/chapter.txt').writeAsString('sample');
    return LocalFolderSource(id:'smb_fake',name:name,path:dir.path,kind:'smb',host:host,port:port,share:share,subpath:subpath);
  }
}

class _FailingRefreshFolders implements LocalFolderAccess {
  final Set<String> failIds;
  _FailingRefreshFolders(this.failIds);
  @override Future<LocalFolderSource?> pickFolder()async=>null;
  @override Future<LocalFolderSource?> importFiles()async=>null;
  @override Future<void> cleanup(LocalFolderSource source)async{}
  @override Future<void> refresh(LocalFolderSource source)async{
    if(failIds.contains(source.id))throw StateError('폴더 접근 실패');
  }
}
