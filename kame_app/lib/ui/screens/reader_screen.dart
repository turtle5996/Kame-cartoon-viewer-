import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import '../../core/app_controller.dart';
import '../../core/models.dart';
import '../../core/navigation.dart';
import '../../core/text_decoder.dart';
import '../../data/platform/foldable_posture.dart';
import '../../data/platform/orientation_lock.dart';
import '../theme/kame_theme.dart';
import 'home_shell.dart';
import 'settings_screen.dart';

export '../../data/platform/orientation_lock.dart'
    show appDefaultOrientations, readerOrientations;

class ReaderScreen extends StatefulWidget {
  final AppController controller;final Book book;
  const ReaderScreen({super.key,required this.controller,required this.book});
  @override State<ReaderScreen> createState()=>_ReaderScreenState();
}
class _ReaderScreenState extends State<ReaderScreen> with SingleTickerProviderStateMixin,WidgetsBindingObserver {
  AppController get a=>widget.controller;
  ReaderSettings get activeSettings=>a.settings.effectiveFor(book);
  late Book book=widget.book;
  BookManifest? manifest;PdfDocument? pdf;
  int index=0,textPage=0,count=1,epoch=0;
  double offset=0;String? text,error;
  List<int> anchors=[0];List<String> columns=[];
  final images=<int,ui.Image>{};final wide=<int,bool>{};Set<int> soloPages={};
  final Map<int,Future<ui.Image>> _pendingImages={};
  bool chrome=false,loading=true,turning=false,panel=false,_preparingTurn=false;
  int _turnSeq=0;
  Timer? chromeTimer;
  late final AnimationController animation;
  Widget? outgoing,incoming,_outLayer,_inLayer,_outPageContent;
  Widget? _outLeftHalf,_outRightHalf,_inLeftHalf,_inRightHalf;
  bool _isSpreadCurl=false;
  Size contentSize=Size.zero,viewport=Size.zero,_mediaSize=const Size(1080,1920);
  double _dpr=2.0;
  Size outgoingSize=Size.zero,incomingSize=Size.zero;
  int outgoingCount=1,incomingCount=1;
  int outgoingVisualCount=1,incomingVisualCount=1,_frameVisualCount=1;
  double outgoingLeftWidth=0,incomingLeftWidth=0,_frameLeftWidth=0;
  double _outLeftW=0,_outRightW=0,_inLeftW=0,_inRightW=0;
  bool outgoingWide=false,incomingWide=false,_frameIsWide=false;
  bool spread=false;double? dragSeek;double drag=0;int delta=1;bool dragging=false;bool dragLocked=false;bool deferredDrag=false;
  ScrollController? _scrollController;
  final GlobalKey _scrollViewportKey=GlobalKey();
  final Key _centerKey=const ValueKey('scroll-center');
  int _scrollAnchorIndex=0,_scrollSession=0;
  bool _scrollAtBottom=false,_restoringTextScroll=false;
  Timer? _saveTimer;
  String lastPagedTransition='curl';
  final Map<int,double> _scrollRatios={};
  final Map<int,String> _scrollTexts={};
  final Set<int> _scrollLoading={};
  final Map<int,GlobalKey> _scrollItemKeys={};
  late ReaderSettings _lastAppliedSettings;
  late FoldPosture _lastObservedPosture;
  bool get isScroll=>activeSettings.transition=='scroll';
  bool get isSingleText=>isText&&total==1;
  bool get alwaysShowChrome=>activeSettings.alwaysShowChrome;
  void _resetScrollController(){_scrollController?.dispose();_scrollController=ScrollController();}
  void _onControllerChanged(){
    if(!mounted)return;
    final postureChanged=a.activePosture!=_lastObservedPosture;
    _lastObservedPosture=a.activePosture;
    final current=activeSettings;
    if(_lastAppliedSettings.sameEffectiveValues(current)){
      if(postureChanged)unawaited(applyOrientation());
      return;
    }
    _applyLiveSettingsChange(forceOrientation:postureChanged);
  }
  void _applyLiveSettingsChange({bool forceOrientation=false}){
    final prev=_lastAppliedSettings;
    final next=activeSettings;
    _lastAppliedSettings=next.clone();
    final wasScroll=prev.transition=='scroll';
    final nowScroll=next.transition=='scroll';
    if(turning&&!_preparingTurn&&!dragging){
      _commitTurnImmediately(scheduleSave:false,prefetch:false);
    }
    if(forceOrientation||prev.orientationLock!=next.orientationLock){
      unawaited(applyOrientation());
    }
    if(!viewport.isEmpty){
      spread=doublePage(viewport);
    }
    if(next.alwaysShowChrome){
      chromeTimer?.cancel();
      chrome=true;
    }else if(prev.alwaysShowChrome&&!panel){
      chrome=false;
      chromeTimer?.cancel();
    }
    if(!nowScroll){
      lastPagedTransition=next.transition;
    }
    if(!nowScroll&&isText){
      paginate();
    }
    if(nowScroll!=wasScroll&&!loading&&manifest!=null){
      if(nowScroll){
        if(isSingleText){
          _resetScrollController();
          _scrollSession++;
          _restoreSingleTextScroll();
        }else{
          _scrollAnchorIndex=index;
          _scrollSession++;
          _resetScrollController();
        }
      }else if(isText){
        paginate();
      }
    }
    if(!loading&&!turning&&manifest!=null){
      unawaited(
        prepare().then((_){
          if(mounted){
            setState((){});
            _prefetchAdjacent();
          }
        }).catchError((Object e){
          if(mounted)setState(()=>error='$e');
        }),
      );
    }
    if(mounted)setState((){});
  }
  @override void initState(){super.initState();_lastAppliedSettings=activeSettings.clone();_lastObservedPosture=a.activePosture;chrome=alwaysShowChrome;_scrollController=ScrollController();if(activeSettings.transition!='scroll')lastPagedTransition=activeSettings.transition;animation=AnimationController(vsync:this,duration:const Duration(milliseconds:250));a.addListener(_onControllerChanged);WidgetsBinding.instance.addObserver(this);applyOrientation();SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);load();}
  @override void didChangeDependencies(){super.didChangeDependencies();final mq=MediaQuery.maybeOf(context);if(mq!=null){_dpr=mq.devicePixelRatio.clamp(1.0,3.0);if(mq.size.width>0&&mq.size.height>0)_mediaSize=mq.size;}}
  Future<void> applyOrientation()=>applyAppOrientation(activeSettings.orientationLock,size:viewport.isEmpty?_mediaSize:viewport);
  @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.resumed){unawaited(applyOrientation());return;}if(turning&&!_preparingTurn&&!dragging)_commitTurnImmediately(scheduleSave:false,prefetch:false);unawaited(save());}
  @override void dispose(){a.removeListener(_onControllerChanged);if(_saveTimer?.isActive??false){_saveTimer?.cancel();if(turning&&!_preparingTurn)turning=false;unawaited(save());}epoch++;_turnSeq++;chromeTimer?.cancel();_saveTimer?.cancel();_scrollController?.dispose();animation.dispose();WidgetsBinding.instance.removeObserver(this);_pendingImages.clear();for(final image in images.values){image.dispose();}images.clear();pdf?.dispose();unawaited(applyAppOrientation(a.settings.orientationLock,size:viewport.isEmpty?_mediaSize:viewport));SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);super.dispose();}
  bool get firstSingle=>activeSettings.coverSingle;
  bool isSoloPage(int i)=>isSoloIndex(i,firstSingle:firstSingle,soloPages:soloPages);
  Widget _centeredLayer(Widget child,Size size)=>RepaintBoundary(child:Center(child:SizedBox.fromSize(size:size,child:child)));
  Widget _halfLayer(Widget child,Size size,double halfWidth,bool rightHalf)=>RepaintBoundary(
    child:SizedBox(
      width:halfWidth,
      height:size.height,
      child:ClipRect(
        child:OverflowBox(
          alignment:rightHalf?Alignment.centerRight:Alignment.centerLeft,
          minWidth:size.width,
          maxWidth:size.width,
          minHeight:size.height,
          maxHeight:size.height,
          child:SizedBox.fromSize(size:size,child:child),
        ),
      ),
    ),
  );
  void _clearTransitionLayers(){outgoing=null;incoming=null;_outLayer=null;_inLayer=null;_outPageContent=null;_outLeftHalf=null;_outRightHalf=null;_inLeftHalf=null;_inRightHalf=null;_isSpreadCurl=false;outgoingSize=Size.zero;incomingSize=Size.zero;outgoingCount=1;incomingCount=1;outgoingVisualCount=1;incomingVisualCount=1;outgoingLeftWidth=0;incomingLeftWidth=0;_outLeftW=0;_outRightW=0;_inLeftW=0;_inRightW=0;outgoingWide=false;incomingWide=false;}
  void _prepareTransitionLayers(){
    if(outgoing==null||incoming==null)return;
    _outLayer=_centeredLayer(outgoing!,outgoingSize);
    _inLayer=_centeredLayer(incoming!,incomingSize);
    _outPageContent=RepaintBoundary(child:SizedBox.fromSize(size:outgoingSize,child:outgoing!));
    final outSpansSpine=outgoingVisualCount==2||(spread&&outgoingWide);
    final inSpansSpine=incomingVisualCount==2||(spread&&incomingWide);
    _isSpreadCurl=outgoingSize.width>2&&
        outgoingSize.height>2&&
        incomingSize.width>2&&
        incomingSize.height>2&&
        (outgoingVisualCount==2||(spread&&outSpansSpine&&inSpansSpine));
    if(_isSpreadCurl){
      final outLW=(outgoingLeftWidth>0?outgoingLeftWidth:outgoingSize.width/2).clamp(1.0,outgoingSize.width-1.0);
      final outRW=(outgoingSize.width-outLW).clamp(1.0,outgoingSize.width-1.0);
      final inLW=(incomingLeftWidth>0?incomingLeftWidth:incomingSize.width/2).clamp(1.0,incomingSize.width-1.0);
      final inRW=(incomingSize.width-inLW).clamp(1.0,incomingSize.width-1.0);
      _outLeftW=outLW;_outRightW=outRW;_inLeftW=inLW;_inRightW=inRW;
      _outLeftHalf=_halfLayer(outgoing!,outgoingSize,outLW,false);
      _outRightHalf=_halfLayer(outgoing!,outgoingSize,outRW,true);
      _inLeftHalf=_halfLayer(incoming!,incomingSize,inLW,false);
      _inRightHalf=_halfLayer(incoming!,incomingSize,inRW,true);
    }else{
      _outLeftW=0;_outRightW=0;_inLeftW=0;_inRightW=0;
      _outLeftHalf=null;_outRightHalf=null;_inLeftHalf=null;_inRightHalf=null;
    }
  }
  Future<void> load({bool fromStart=false})async{
    final token=++epoch;_turnSeq++;_saveTimer?.cancel();animation.stop();
    setState((){loading=true;error=null;turning=false;_preparingTurn=false;dragging=false;_clearTransitionLayers();});
    try{
      final m=await a.repository!.manifest(book.id);if(!mounted||token!=epoch)return;
      await pdf?.dispose();pdf=null;_pendingImages.clear();for(final image in images.values){image.dispose();}images.clear();wide.clear();_scrollRatios.clear();_scrollTexts.clear();_scrollLoading.clear();_scrollItemKeys.clear();_scrollAtBottom=false;text=null;columns=[];
      manifest=m;index=fromStart?0:((m.position['item']??0) as num).toInt();offset=fromStart?0:((m.position['offset']??0) as num).toDouble();
      soloPages=fromStart?{}:((m.position['soloPages'] as List?)?.whereType<num>().map((n)=>n.toInt()).where((n)=>n>=0).toSet()??{});
      if(m.kind=='pdf'){
        pdf=await PdfDocument.openData(await a.repository!.page(book.id,0),sourceName:book.id);
        index=fromStart?0:((m.position['pdfPage']??1) as num).toInt()-1;
        for(var i=0;i<pdf!.pages.length;i++){
          wide[i]=isWideDimensions(pdf!.pages[i].width,pdf!.pages[i].height);
          if(pdf!.pages[i].height>0)_scrollRatios[i]=pdf!.pages[i].width/pdf!.pages[i].height;
        }
      }
      index=index.clamp(0,math.max(0,total-1));
      if(total==0)throw StateError('읽을 수 있는 페이지가 없습니다');
      if(activeSettings.transition!='scroll')lastPagedTransition=activeSettings.transition;
      if(alwaysShowChrome){chrome=true;chromeTimer?.cancel();}
      _scrollAnchorIndex=index;_scrollSession++;_resetScrollController();
      await prepare();if(!mounted||token!=epoch)return;
      setState(()=>loading=false);
      if(isScroll&&isSingleText&&offset>0){_restoreSingleTextScroll();}
      await save();
      _prefetchAdjacent();
    }catch(e){if(mounted&&token==epoch)setState((){loading=false;error='$e';});}
  }
  void _restoreSingleTextScroll(){
    _restoringTextScroll=true;
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||_scrollController==null||!_scrollController!.hasClients){_restoringTextScroll=false;return;}
      final maxS=_scrollController!.position.maxScrollExtent;
      if(maxS<=4){_scrollAtBottom=true;}else{
        final target=(offset.clamp(0.0,1.0)*maxS).clamp(0.0,maxS);
        _scrollController!.jumpTo(target);
        _scrollAtBottom=target>=maxS-24;
      }
      _restoringTextScroll=false;
      if(mounted)setState((){});
    });
  }
  int get total=>pdf?.pages.length??manifest?.pages.length??0;
  bool get isText=>pdf==null&&manifest?.pages[index].kind=='text';
  bool doublePage(Size s)=>activeSettings.spread=='double'||(activeSettings.spread=='auto'&&s.width>s.height);
  Future<ui.Image> _decodeImage(Uint8List bytes)async{
    final buffer=await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try{
      descriptor=await ui.ImageDescriptor.encoded(buffer);
      final origW=descriptor.width;
      final origH=descriptor.height;
      final vp=viewport.isEmpty?_mediaSize:viewport;
      int? targetWidth;
      int? targetHeight;
      if(origW>0&&origH>0&&vp.width>0&&vp.height>0){
        if(isScroll){
          final maxW=(math.min(vp.width,860.0)*_dpr*1.15).round().clamp(512,1600);
          if(origW>maxW&&(maxW/origW)<0.92)targetWidth=maxW;
        }else{
          final wideImg=isWideDimensions(origW,origH);
          final availW=(!wideImg&&spread)?vp.width*0.55:vp.width;
          final maxW=(availW*_dpr*1.15).round().clamp(480,1920);
          final maxH=(vp.height*_dpr*1.15).round().clamp(480,1920);
          final scaleW=origW>maxW?maxW/origW:1.0;
          final scaleH=origH>maxH?maxH/origH:1.0;
          final scale=math.min(scaleW,scaleH);
          if(scale<0.92){
            if(scaleW<=scaleH){targetWidth=math.max(1,(origW*scale).round());}
            else{targetHeight=math.max(1,(origH*scale).round());}
          }
        }
      }
      codec=await descriptor.instantiateCodec(targetWidth:targetWidth,targetHeight:targetHeight);
      final frame=await codec.getNextFrame();
      return frame.image;
    }finally{
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
  Future<ui.Image> imageAt(int i){
    final cached=images[i];
    if(cached!=null)return Future<ui.Image>.value(cached);
    final pending=_pendingImages[i];
    if(pending!=null)return pending;
    final token=epoch;
    final future=()async{
      ui.Image image;
      if(pdf!=null){
        final page=pdf!.pages[i];
        final vp=viewport.isEmpty?_mediaSize:viewport;
        final targetMax=math.min(1800.0,math.max(vp.width,vp.height)*_dpr*1.15).clamp(720.0,1800.0);
        final scale=math.min(2.5,targetMax/math.max(1.0,math.max(page.width,page.height)));
        final rendered=await page.render(fullWidth:page.width*scale,fullHeight:page.height*scale);
        if(rendered==null)throw StateError('PDF 페이지를 렌더링할 수 없습니다');
        image=await rendered.createImage();rendered.dispose();
      }else{
        final bytes=await a.repository!.page(book.id,i);
        if(!mounted||token!=epoch)throw StateError('리더 닫힘');
        image=await _decodeImage(bytes);
      }
      if(!mounted||token!=epoch){image.dispose();throw StateError('리더 닫힘');}
      final existing=images[i];
      if(existing!=null){image.dispose();return existing;}
      images[i]=image;wide[i]=isWideDimensions(image.width,image.height);
      if(image.height>0)_scrollRatios[i]=image.width/image.height;
      return image;
    }();
    _pendingImages[i]=future;
    unawaited(future.then(
      (_){if(identical(_pendingImages[i],future))_pendingImages.remove(i);},
      onError:(_){if(identical(_pendingImages[i],future))_pendingImages.remove(i);},
    ));
    return future;
  }
  void _evictDistantImages(){
    if(turning)return;
    final evicted=<ui.Image>[];
    final remove=images.keys.where((k)=>(k-index).abs()>4).toList();
    for(final k in remove){final old=images.remove(k);if(old!=null)evicted.add(old);}
    if(evicted.isNotEmpty){WidgetsBinding.instance.addPostFrameCallback((_){for(final img in evicted){img.dispose();}});}
  }
  void _prefetchAdjacent(){
    if(isScroll||isText||manifest==null||loading||turning)return;
    final token=epoch;
    final seq=_turnSeq;
    final candidates=<int>[index+count,index+count+1,index-1,if(spread)index-2];
    unawaited(()async{
      for(final p in candidates){
        if(!mounted||token!=epoch||seq!=_turnSeq||isScroll||turning)return;
        if(p<0||p>=total)continue;
        if(pdf==null&&manifest!.pages[p].kind!='image')continue;
        if(images.containsKey(p)||_pendingImages.containsKey(p))continue;
        try{await imageAt(p);}catch(_){}
      }
    }());
  }
  Future<void> _ensureScrollItem(int i)async {
    if(i<0||i>=total||_scrollLoading.contains(i))return;
    final token=epoch;
    if(pdf==null&&manifest!.pages[i].kind=='text'){
      if(_scrollTexts.containsKey(i))return;
      _scrollLoading.add(i);
      try{
        final decoded=decodeBookText(await a.repository!.page(book.id,i));
        if(!mounted||token!=epoch)return;
        _scrollTexts[i]=decoded;
        setState((){});
      }catch(_){
      }finally{_scrollLoading.remove(i);}
      return;
    }
    if(images.containsKey(i))return;
    _scrollLoading.add(i);
    try{
      await imageAt(i);
      if(!mounted||token!=epoch)return;
      final evicted=<ui.Image>[];
      final remove=images.keys.where((k)=>(k-index).abs()>6&&(k-i).abs()>4).toList();
      for(final k in remove){final old=images.remove(k);if(old!=null)evicted.add(old);}
      setState((){});
      if(evicted.isNotEmpty){WidgetsBinding.instance.addPostFrameCallback((_){for(final img in evicted){img.dispose();}});}
    }catch(_){
    }finally{_scrollLoading.remove(i);}
  }
  void _scheduleSave(){_saveTimer?.cancel();_saveTimer=Timer(const Duration(milliseconds:400),(){if(mounted)unawaited(save());});}
  Future<void> prepare()async {
    if(isScroll){
      count=1;
      if(isSingleText){
        text??=decodeBookText(await a.repository!.page(book.id,0));
        return;
      }
      text=null;columns=[];
      await _ensureScrollItem(index);
      if(index+1<total)unawaited(_ensureScrollItem(index+1));
      return;
    }
    if(isText){text=decodeBookText(await a.repository!.page(book.id,index));paginate();count=1;return;}
    text=null;columns=[];
    await imageAt(index);count=1;
    if(spread&&!isSoloPage(index)&&wide[index]!=true&&index+1<total&&(pdf!=null||manifest!.pages[index+1].kind=='image')){await imageAt(index+1);if(wide[index+1]!=true)count=2;}
    _evictDistantImages();
  }
  TextStyle get textStyle=>TextStyle(fontSize:activeSettings.font,height:activeSettings.line,color:KameColors.of(context).text);
  void paginate(){
    if(text==null||viewport.isEmpty)return;
    final width=math.max(40.0,(viewport.width-48-(spread?32:0))/(spread?2:1));final height=math.max(40.0,viewport.height-48);
    final value=text!;anchors=[];columns=[];var start=0;
    while(start<value.length){
      var low=start+1,high=math.min(value.length,start+20000),end=low;
      while(low<=high){final mid=(low+high)~/2;final painter=TextPainter(text:TextSpan(text:value.substring(start,mid),style:textStyle),textDirection:TextDirection.ltr)..layout(maxWidth:width);
        if(painter.height<=height){end=mid;low=mid+1;}else{high=mid-1;}painter.dispose();}
      if(end<value.length&&end>start&&value.codeUnitAt(end-1)>=0xd800&&value.codeUnitAt(end-1)<=0xdbff)end--;
      if(end<=start)end=math.min(start+2,value.length);
      anchors.add(start);columns.add(value.substring(start,end));start=end;
    }
    if(columns.isEmpty){anchors=[0];columns=[''];}
    final target=(offset*value.length).floor();var column=anchors.lastIndexWhere((p)=>p<=target);column=math.max(0,column);textPage=column~/(spread?2:1);
  }
  int get textTotal=>(columns.length/(spread?2:1)).ceil().clamp(1,1<<30);
  Future<void> save()async {
    _saveTimer?.cancel();
    if(manifest==null||loading||turning)return;
    final double fraction;
    if(isScroll){
      if(isSingleText){fraction=_scrollAtBottom?1.0:offset.clamp(0.0,0.999);}
      else{fraction=_scrollAtBottom?1.0:((index+0.5)/math.max(1,total)).clamp(0.0,0.999);}
    }else{
      fraction=pdf!=null?(index+count)/total:isText?(index+(textPage+1)/textTotal)/total:(index+count)/total;
    }
    final pos=<String,dynamic>{'item':pdf==null?index:0,'offset':(isScroll&&isSingleText&&_scrollAtBottom)?0.999:offset,'pdfPage':pdf!=null?index+1:1};
    if(soloPages.isNotEmpty)pos['soloPages']=soloPages.toList()..sort();
    try{await a.repository!.saveProgress(book.id,pos,fraction.clamp(0,1));}catch(e){if(mounted)setState(()=>error='진행도 저장 실패: $e');}
  }
  Future<void> shiftSpread()async{
    if(_preparingTurn||loading||manifest==null||!spread||isText)return;
    if(turning)_commitTurnImmediately(scheduleSave:false,prefetch:false);
    if(count==2){
      if(!soloPages.add(index))soloPages.remove(index);
      if(index+1<total){index=index+1;offset=0;}
      await prepare();if(mounted)setState((){});await save();_prefetchAdjacent();resetTimer();return;
    }
    if(wide[index]!=true&&isSoloPage(index)){
      if(!soloPages.add(index))soloPages.remove(index);
      await prepare();if(mounted)setState((){});await save();_prefetchAdjacent();resetTimer();return;
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('단독 페이지라 짝을 바꿀 수 없습니다')));
  }
  void toggleChrome(){if(alwaysShowChrome){chromeTimer?.cancel();if(!chrome)setState(()=>chrome=true);return;}setState(()=>chrome=!chrome);resetTimer();}
  void resetTimer(){chromeTimer?.cancel();if(alwaysShowChrome){chrome=true;return;}if(chrome)chromeTimer=Timer(const Duration(seconds:3),(){if(mounted&&!panel)setState(()=>chrome=false);});}
  Future<void> chapter(int direction)async {
    if(turning&&!_preparingTurn)_commitTurnImmediately(scheduleSave:false,prefetch:false);
    final chapters=a.books.where((b)=>b.available&&b.folder.join('\u0000')==book.folder.join('\u0000')).toList()..sort((a,b)=>compareKoreanNatural(a.title,b.title));
    final target=chapters.indexWhere((b)=>b.id==book.id)+direction;
    if(target<0||target>=chapters.length){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(direction>0?'이 작품의 마지막 화입니다':'이 작품의 첫 화입니다')));return;}
    await save();book=chapters[target];_lastAppliedSettings=activeSettings.clone();await applyOrientation();spread=doublePage(viewport);await load(fromStart:true);
  }
  void _commitTurnImmediately({bool scheduleSave=true,bool prefetch=true}){
    if(!turning||_preparingTurn)return;
    _turnSeq++;
    animation.stop();
    turning=false;dragging=false;
    _clearTransitionLayers();
    _evictDistantImages();
    if(scheduleSave)_scheduleSave();
    if(prefetch)_prefetchAdjacent();
  }
  Future<bool> beginTurn(int direction,{bool interactive=false})async {
    if(loading||_preparingTurn||manifest==null)return false;
    if(turning){
      if(dragging)return false;
      _commitTurnImmediately(scheduleSave:false,prefetch:false);
    }
    final oldIndex=index,oldOffset=offset,oldTextPage=textPage;
    rollbackIndex=index;rollbackOffset=offset;rollbackTextPage=textPage;
    final token=epoch;
    final seq=++_turnSeq;
    turning=true;_preparingTurn=true;delta=direction;dragging=interactive;
    outgoing=frame();outgoingSize=contentSize;outgoingCount=count;outgoingVisualCount=_frameVisualCount;outgoingLeftWidth=_frameLeftWidth;outgoingWide=_frameIsWide;
    try{
      var target=index;var targetText=textPage;
      if(isText&&textPage+direction>=0&&textPage+direction<textTotal){targetText+=direction;}
      else if(direction>0){target=index+count;targetText=0;}
      else {
        target=index-1;targetText=0;
        if(spread&&target>=0&&!isText){
          // Resolve the previous two dimensions before deciding a backward pair.
          for(var i=math.max(0,index-2);i<index;i++){if(pdf!=null||manifest!.pages[i].kind=='image')await imageAt(i);}
          if(!mounted||token!=epoch||seq!=_turnSeq)return false;
          target=previousPage(index,List.generate(total,(i)=>wide[i]??true),spread,firstSingle:firstSingle,soloPages:soloPages);
        }
      }
      if(target<0||target>=total){
        turning=false;_preparingTurn=false;dragging=false;_clearTransitionLayers();
        if(!interactive&&direction>0)await chapter(1);
        return false;
      }
      index=target;
      if(index!=oldIndex){offset=direction < 0 ? 0.999 : 0;await prepare();}else{textPage=targetText;offset=anchors[math.min(anchors.length-1,textPage*(spread?2:1))]/math.max(1,text!.length);}
      if(!mounted||token!=epoch||seq!=_turnSeq)return false;
      incoming=frame();incomingSize=contentSize;incomingCount=count;incomingVisualCount=_frameVisualCount;incomingLeftWidth=_frameLeftWidth;incomingWide=_frameIsWide;
      _prepareTransitionLayers();
      _preparingTurn=false;
      animation.value=0;
      if(!mounted||token!=epoch||seq!=_turnSeq)return false;
      if(activeSettings.transition=='none'||MediaQuery.of(context).disableAnimations){setState((){});await settle(true,seq:seq);return true;}
      if(interactive){animation.value=drag;setState((){});return true;}
      setState((){});
      await settle(true,seq:seq);return true;
    }catch(e){
      if(seq==_turnSeq){
        index=oldIndex;offset=oldOffset;textPage=oldTextPage;
        turning=false;_preparingTurn=false;dragging=false;_clearTransitionLayers();
        if(mounted)setState(()=>error='$e');
      }
      return false;
    }
  }
  int rollbackIndex=0,rollbackTextPage=0;double rollbackOffset=0;
  Future<void> settle(bool commit,{int? seq})async {
    final activeSeq=seq??_turnSeq;
    if(!turning||activeSeq!=_turnSeq)return;
    final mode=activeSettings.transition;
    final baseMs=mode=='slide'?210:250;
    if(mode!='none'&&!MediaQuery.of(context).disableAnimations){
      final targetVal=commit?1.0:0.0;
      final dist=(targetVal-animation.value).abs();
      final ms=math.max(70,(baseMs*dist).round());
      try{
        await animation.animateTo(targetVal,duration:Duration(milliseconds:ms),curve:Curves.easeOutCubic).orCancel;
      }on TickerCanceled{
        return;
      }
    }
    if(!mounted||activeSeq!=_turnSeq)return;
    if(!commit){index=rollbackIndex;offset=rollbackOffset;textPage=rollbackTextPage;await prepare();if(!mounted||activeSeq!=_turnSeq)return;}
    setState((){turning=false;_preparingTurn=false;dragging=false;_clearTransitionLayers();});
    _evictDistantImages();
    if(commit){_scheduleSave();}
    _prefetchAdjacent();
  }
  Future<void> showSettings() async {
    panel = true;
    chromeTimer?.cancel();
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final c = KameColors.of(context);
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * .82,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 26),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: c.line,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '읽기 설정',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  ListenableBuilder(
                    listenable: a,
                    builder: (context, _) => ReadingSettings(
                      controller: a,
                      book: book,
                      onChanged: _onControllerChanged,
                    ),
                  ),
                  if (a.mode == LibraryMode.server &&
                      a.me['admin'] == true &&
                      !isText)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: OutlinedButton(
                        onPressed: () => reportAction(context, () async {
                          await (a.repository as dynamic).api(
                            '/books/${book.id}/cover',
                            method: 'PUT',
                            body: {'page': index},
                          );
                        }),
                        child: const Text('현재 페이지를 표지로'),
                      ),
                    ),
                  const Divider(height: 24),
                  Text(
                    '목차 · 파일 순서 (${manifest?.pages.length ?? 0})',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < (manifest?.pages.length ?? 0); i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Material(
                        color: i == index ? c.soft : c.surface2,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                          side: BorderSide(
                            color: i == index
                                ? c.blue.withValues(alpha: 0.35)
                                : c.line,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(11),
                          onTap: () {
                            Navigator.pop(context);
                            seek(i);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Text(
                              '${i + 1}. ${manifest!.pages[i].name}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: i == index
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: i == index ? c.blue : c.text,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
    panel = false;
    try {
      await applyOrientation();
      await prepare();
    } catch (e) {
      if (mounted) error = '$e';
    } finally {
      if (mounted) {
        setState(() => chrome = true);
        _prefetchAdjacent();
        resetTimer();
      }
    }
  }
  Future<void> seek(int target)async{
    if(_preparingTurn||loading)return;
    if(turning)_commitTurnImmediately(scheduleSave:false,prefetch:false);
    index=target.clamp(0,math.max(0,total-1));
    offset=0;_scrollAtBottom=false;
    if(isScroll&&!isSingleText){_scrollAnchorIndex=index;_scrollSession++;_resetScrollController();}
    await reportAction(context,()async{await prepare();if(mounted)setState((){});await save();_prefetchAdjacent();});
  }
  bool get textSeek=>isText&&total==1;
  int get seekTotal=>(isScroll&&isSingleText)?1001:(isScroll?total:(textSeek?textTotal:total));
  String get spreadLabel=>activeSettings.spread=='auto'?'자동 배치':activeSettings.spread=='double'?'두쪽 보기':'한쪽 보기';
  Future<void> finishSeek(double value)async{
    if(_preparingTurn||loading)return;
    if(turning)_commitTurnImmediately(scheduleSave:false,prefetch:false);
    if(isScroll&&isSingleText){
      final frac=(value/1000).clamp(0.0,1.0);
      if(_scrollController!=null&&_scrollController!.hasClients){
        final maxS=_scrollController!.position.maxScrollExtent;
        _scrollController!.jumpTo(frac*maxS);
      }
      offset=frac>=0.995?0.999:frac;
      _scrollAtBottom=frac>=0.995;
      setState(()=>dragSeek=null);await save();
      return;
    }
    if(!isScroll&&textSeek){
      textPage=value.round().clamp(0,textTotal-1);
      offset=anchors[math.min(anchors.length-1,textPage*(spread?2:1))]/math.max(1,text!.length);
      setState(()=>dragSeek=null);await save();
    }else{setState(()=>dragSeek=null);await seek(value.round());}
  }
  List<String> _scrollTextChunks(String value){
    if(value.length<=3500)return [value];
    final out=<String>[];
    final buf=StringBuffer();
    for(final line in value.split('\n')){
      if(buf.length+line.length>3200&&buf.isNotEmpty){
        out.add(buf.toString().trimRight());
        buf.clear();
      }
      if(buf.isNotEmpty)buf.write('\n');
      buf.write(line);
    }
    if(buf.isNotEmpty)out.add(buf.toString());
    return out.isEmpty?[value]:out;
  }
  Widget _buildScrollEndCard(){
    final c=KameColors.of(context);
    final chapters=a.books.where((b)=>b.available&&b.folder.join('\u0000')==book.folder.join('\u0000')).toList()..sort((a,b)=>compareKoreanNatural(a.title,b.title));
    final cur=chapters.indexWhere((b)=>b.id==book.id);
    final hasPrev=cur>0;
    final hasNext=cur>=0&&cur+1<chapters.length;
    return Center(
      child:ConstrainedBox(
        constraints:const BoxConstraints(maxWidth:740),
        child:Container(
          margin:EdgeInsets.fromLTRB(16,28,16,alwaysShowChrome?24:72),
          padding:const EdgeInsets.all(18),
          decoration:BoxDecoration(
            color:c.surface,
            borderRadius:BorderRadius.circular(18),
            border:Border.all(color:c.line),
            boxShadow:const [BoxShadow(color:Color(0x180B1928),blurRadius:16,offset:Offset(0,6))],
          ),
          child:Wrap(
            alignment:WrapAlignment.spaceBetween,
            crossAxisAlignment:WrapCrossAlignment.center,
            spacing:10,runSpacing:10,
            children:[
              Text(
                hasNext?'다음 화: ${chapters[cur+1].title}':'이 작품의 마지막 화입니다',
                style:TextStyle(fontSize:13.5,fontWeight:FontWeight.w600,color:c.muted),
              ),
              Row(
                mainAxisSize:MainAxisSize.min,
                children:[
                  if(hasPrev)OutlinedButton(onPressed:()=>chapter(-1),child:const Text('‹ 이전화')),
                  if(hasPrev&&hasNext)const SizedBox(width:8),
                  if(hasNext)FilledButton(onPressed:()=>chapter(1),child:const Text('다음화 ›')),
                  if(!hasNext)FilledButton(onPressed:()async{await save();if(mounted)Navigator.pop(context);},child:const Text('서재로')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
  bool _onScrollNotification(ScrollNotification n){
    if(!isScroll||loading||manifest==null||_restoringTextScroll)return false;
    if(n is! ScrollUpdateNotification&&n is! ScrollEndNotification)return false;
    final m=n.metrics;
    final maxS=m.maxScrollExtent;
    final atBottom=maxS<=4?true:m.pixels>=maxS-24;
    if(isSingleText){
      final newOffset=maxS<=4?1.0:(atBottom?0.999:(m.pixels/math.max(1.0,maxS)).clamp(0.0,0.999));
      final oldPct=((_scrollAtBottom?1.0:offset)*100).round();
      final newPct=((atBottom?1.0:newOffset)*100).round();
      offset=newOffset;
      if(atBottom!=_scrollAtBottom||(chrome&&oldPct!=newPct)){
        setState(()=>_scrollAtBottom=atBottom);
      }else{_scrollAtBottom=atBottom;}
      _scheduleSave();
      return false;
    }
    final vpBox=_scrollViewportKey.currentContext?.findRenderObject();
    int? bestIdx;
    double bestDy=-double.infinity;
    int? fallbackIdx;
    double fallbackDy=double.infinity;
    if(vpBox is RenderBox&&vpBox.attached&&vpBox.hasSize){
      final probe=vpBox.localToGlobal(Offset.zero).dy+vpBox.size.height*0.35;
      for(final entry in _scrollItemKeys.entries){
        final ro=entry.value.currentContext?.findRenderObject();
        if(ro is! RenderBox||!ro.attached||!ro.hasSize)continue;
        final dy=ro.localToGlobal(Offset.zero).dy;
        if(dy<=probe&&dy>bestDy){bestDy=dy;bestIdx=entry.key;}
        if(dy<fallbackDy){fallbackDy=dy;fallbackIdx=entry.key;}
      }
    }
    final newIdx=(bestIdx??fallbackIdx??index).clamp(0,math.max<int>(0,total-1));
    if(newIdx!=index||atBottom!=_scrollAtBottom){
      setState((){index=newIdx;_scrollAtBottom=atBottom;offset=0;});
    }
    _scheduleSave();
    return false;
  }
  Widget _buildScrollItem(int i){
    final key=_scrollItemKeys.putIfAbsent(i,()=>GlobalKey());
    final isPdf=pdf!=null;
    final isTxt=!isPdf&&manifest!.pages[i].kind=='text';
    if(isTxt){
      if(!_scrollTexts.containsKey(i))unawaited(_ensureScrollItem(i));
      final chunk=_scrollTexts[i];
      return KeyedSubtree(
        key:key,
        child:Center(
          child:ConstrainedBox(
            constraints:const BoxConstraints(maxWidth:740),
            child:Padding(
              padding:const EdgeInsets.fromLTRB(24,28,24,28),
              child:chunk==null
                  ?const SizedBox(height:180,child:Center(child:CircularProgressIndicator(strokeWidth:2)))
                  :Text(chunk,style:textStyle),
            ),
          ),
        ),
      );
    }
    if(!images.containsKey(i))unawaited(_ensureScrollItem(i));
    final img=images[i];
    final maxW=isPdf?math.min(viewport.width-24,900.0):math.min(viewport.width,860.0);
    final ratio=_scrollRatios[i]??0.72;
    final targetH=maxW/math.max(0.1,ratio);
    final Widget media=img!=null
        ?RawImage(image:img,width:maxW,height:maxW/(img.width/math.max(1,img.height)),fit:BoxFit.fill)
        :Container(
            width:maxW,
            height:targetH.clamp(160.0,2400.0),
            color:KameColors.of(context).surface2,
            alignment:Alignment.center,
            child:Text('${i+1} / $total쪽',style:TextStyle(fontSize:13,color:KameColors.of(context).muted)),
          );
    return KeyedSubtree(
      key:key,
      child:Center(
        child:isPdf
            ?Padding(
                padding:const EdgeInsets.symmetric(horizontal:12,vertical:7),
                child:ClipRRect(
                  borderRadius:BorderRadius.circular(10),
                  child:DecoratedBox(
                    decoration:BoxDecoration(color:KameColors.of(context).surface),
                    child:media,
                  ),
                ),
              )
            :media,
      ),
    );
  }
  Widget _buildScrollBody(){
    if(isSingleText){
      final chunks=_scrollTextChunks(text??'');
      return NotificationListener<ScrollNotification>(
        onNotification:_onScrollNotification,
        child:SingleChildScrollView(
          key:ValueKey('scroll-txt-$_scrollSession'),
          controller:_scrollController,
          padding:const EdgeInsets.only(bottom:24),
          child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,
            children:[
              Center(
                child:ConstrainedBox(
                  constraints:const BoxConstraints(maxWidth:740),
                  child:Padding(
                    padding:const EdgeInsets.fromLTRB(24,42,24,20),
                    child:Column(
                      crossAxisAlignment:CrossAxisAlignment.start,
                      children:[for(final chunk in chunks)Padding(padding:const EdgeInsets.only(bottom:12),child:Text(chunk,style:textStyle))],
                    ),
                  ),
                ),
              ),
              _buildScrollEndCard(),
            ],
          ),
        ),
      );
    }
    final anchor=_scrollAnchorIndex.clamp(0,math.max<int>(0,total-1));
    return NotificationListener<ScrollNotification>(
      onNotification:_onScrollNotification,
      child:Container(
        key:_scrollViewportKey,
        child:CustomScrollView(
          key:ValueKey('scroll-$_scrollSession'),
          controller:_scrollController,
          center:_centerKey,
          slivers:[
            if(anchor>0)
              SliverList(
                delegate:SliverChildBuilderDelegate(
                  (context,k)=>_buildScrollItem(anchor-1-k),
                  childCount:anchor,
                ),
              ),
            SliverList(
              key:_centerKey,
              delegate:SliverChildBuilderDelegate(
                (context,k){
                  final idx=anchor+k;
                  if(idx==total)return _buildScrollEndCard();
                  return _buildScrollItem(idx);
                },
                childCount:math.max<int>(0,total-anchor)+1,
              ),
            ),
          ],
        ),
      ),
    );
  }
  Widget frame(){
    if(isText){
      final n=spread?2:1;
      contentSize=Size(math.max(40,viewport.width-48),math.max(40,viewport.height-48));
      _frameVisualCount=n;
      _frameLeftWidth=contentSize.width/2;
      _frameIsWide=false;
      return SizedBox.fromSize(size:contentSize,child:Row(crossAxisAlignment:CrossAxisAlignment.start,textDirection:activeSettings.direction=='rtl'?TextDirection.rtl:TextDirection.ltr,children:List.generate(n,(j){final i=textPage*n+j;return Expanded(child:Padding(padding:EdgeInsets.only(left:j>0?32:0),child:Text(i<columns.length?columns[i]:'',style:textStyle)));})));
    }
    final visible=List.generate(count,(j)=>images[index+j]).whereType<ui.Image>().toList();
    if(visible.isEmpty){
      _frameVisualCount=1;_frameLeftWidth=0;_frameIsWide=false;
      return const SizedBox();
    }
    final ratios=visible.map((i)=>i.width/i.height).toList();final sum=ratios.fold(0.0,(a,b)=>a+b);final h=math.min(viewport.height,viewport.width/sum);
    contentSize=Size(h*sum,h);
    _frameVisualCount=visible.length;
    _frameIsWide=visible.length==1&&isWideDimensions(visible[0].width,visible[0].height);
    if(visible.length==2){
      final rtl=activeSettings.direction=='rtl';
      _frameLeftWidth=h*(rtl?ratios[1]:ratios[0]);
    }else{
      _frameLeftWidth=contentSize.width/2;
    }
    return SizedBox.fromSize(size:contentSize,child:Row(textDirection:activeSettings.direction=='rtl'?TextDirection.rtl:TextDirection.ltr,children:List.generate(visible.length,(j)=>RawImage(image:visible[j],width:h*ratios[j],height:h,fit:BoxFit.fill))));
  }
  Widget _clipHalfTransition(Widget child,Rect childRect,Rect boundRect,double revealT){
    final full=Rect.fromLTWH(0,0,childRect.width,childRect.height);
    final shifted=boundRect.shift(-childRect.topLeft);
    final bounded=Rect.fromLTRB(
      shifted.left.clamp(0.0,childRect.width),
      shifted.top.clamp(0.0,childRect.height),
      shifted.right.clamp(0.0,childRect.width),
      shifted.bottom.clamp(0.0,childRect.height),
    );
    if((bounded.left-full.left).abs()<0.5&&
        (bounded.top-full.top).abs()<0.5&&
        (bounded.right-full.right).abs()<0.5&&
        (bounded.bottom-full.bottom).abs()<0.5){
      return child;
    }
    final clipRect=Rect.lerp(bounded,full,revealT.clamp(0.0,1.0))??full;
    return ClipRect(clipper:_RectClipper(clipRect),child:child);
  }
  Widget _spineShadow({required double alpha,required bool fadeToRight})=>IgnorePointer(
    child:DecoratedBox(
      decoration:BoxDecoration(
        gradient:LinearGradient(
          begin:fadeToRight?Alignment.centerLeft:Alignment.centerRight,
          end:fadeToRight?Alignment.centerRight:Alignment.centerLeft,
          colors:[Colors.black.withValues(alpha:alpha),Colors.transparent],
        ),
      ),
    ),
  );
  Widget animatedFrame(){
    if(turning&&outgoing!=null&&incoming==null&&!outgoingSize.isEmpty){
      return SizedBox.fromSize(size:outgoingSize,child:outgoing!);
    }
    if(outgoing==null||incoming==null||_outLayer==null||_inLayer==null)return frame();
    return AnimatedBuilder(animation:animation,builder:(context,_){
      final p=animation.value.clamp(0.0,1.0);
      final sign=(activeSettings.direction=='rtl'?-1.0:1.0)*delta;
      if(activeSettings.transition=='none')return _inLayer!;
      final transitionSize=Size(math.max(outgoingSize.width,incomingSize.width),math.max(outgoingSize.height,incomingSize.height));
      if(activeSettings.transition=='slide'){
        final slideSign=-sign;
        return SizedBox.fromSize(
          size:transitionSize,
          child:ClipRect(
            child:Stack(children:[
              Transform.translate(offset:Offset(slideSign*p*transitionSize.width,0),child:_outLayer!),
              Transform.translate(offset:Offset(-slideSign*(1.0-p)*transitionSize.width,0),child:_inLayer!),
            ]),
          ),
        );
      }
      final right=sign<0;
      if(_isSpreadCurl&&_outLeftHalf!=null&&_outRightHalf!=null&&_inLeftHalf!=null&&_inRightHalf!=null){
        final outLeft=(transitionSize.width-outgoingSize.width)/2;
        final outTop=(transitionSize.height-outgoingSize.height)/2;
        final outSeam=outLeft+_outLeftW;
        final inLeft=(transitionSize.width-incomingSize.width)/2;
        final inTop=(transitionSize.height-incomingSize.height)/2;
        final inSeam=inLeft+_inLeftW;
        final outLeftRect=Rect.fromLTWH(outLeft,outTop,_outLeftW,outgoingSize.height);
        final outRightRect=Rect.fromLTWH(outSeam,outTop,_outRightW,outgoingSize.height);
        final inLeftRect=Rect.fromLTWH(inLeft,inTop,_inLeftW,incomingSize.height);
        final inRightRect=Rect.fromLTWH(inSeam,inTop,_inRightW,incomingSize.height);
        final firstHalf=p<=0.5;
        final t=firstHalf?(p*2.0).clamp(0.0,1.0):((p-0.5)*2.0).clamp(0.0,1.0);
        final angle=(firstHalf?t:(1.0-t))*(math.pi*0.498);
        final shadeAlpha=0.20*math.sin(angle);
        final shadowAlpha=0.24*math.sin(angle);
        final leafRect=firstHalf?(right?outLeftRect:outRightRect):(right?inRightRect:inLeftRect);
        final leafAlign=firstHalf?(right?Alignment.centerRight:Alignment.centerLeft):(right?Alignment.centerLeft:Alignment.centerRight);
        final leafRotate=(firstHalf?sign:-sign)*angle;
        final leafChild=firstHalf?(right?_outLeftHalf!:_outRightHalf!):(right?_inRightHalf!:_inLeftHalf!);
        final perspective=math.min(0.0011,0.38/math.max(240.0,leafRect.width));
        final shadowOnRight=firstHalf?!right:right;
        final shadowSeamX=firstHalf?outSeam:inSeam;
        final shadowTop=firstHalf?outTop:inTop;
        final shadowHeight=firstHalf?outgoingSize.height:incomingSize.height;
        final shadowMaxW=shadowOnRight?(firstHalf?_outRightW:_inRightW):(firstHalf?_outLeftW:_inLeftW);
        final shadowWidth=math.min(26.0,shadowMaxW);
        final leftBgRect=right?inLeftRect:outLeftRect;
        final leftBgChild=right
            ?(firstHalf?_clipHalfTransition(_inLeftHalf!,inLeftRect,outLeftRect,t):_inLeftHalf!)
            :(firstHalf?_outLeftHalf!:_clipHalfTransition(_outLeftHalf!,outLeftRect,inLeftRect,1.0-t));
        final rightBgRect=right?outRightRect:inRightRect;
        final rightBgChild=right
            ?(firstHalf?_outRightHalf!:_clipHalfTransition(_outRightHalf!,outRightRect,inRightRect,1.0-t))
            :(firstHalf?_clipHalfTransition(_inRightHalf!,inRightRect,outRightRect,t):_inRightHalf!);
        return SizedBox.fromSize(
          size:transitionSize,
          child:Stack(
            clipBehavior:Clip.none,
            children:[
              Positioned(
                left:leftBgRect.left,
                top:leftBgRect.top,
                width:leftBgRect.width,
                height:leftBgRect.height,
                child:leftBgChild,
              ),
              Positioned(
                left:rightBgRect.left,
                top:rightBgRect.top,
                width:rightBgRect.width,
                height:rightBgRect.height,
                child:rightBgChild,
              ),
              if(shadowAlpha>0.004&&shadowWidth>0.5)
                Positioned(
                  left:shadowOnRight?shadowSeamX:math.max(0.0,shadowSeamX-shadowWidth),
                  top:shadowTop,
                  width:shadowWidth,
                  height:shadowHeight,
                  child:_spineShadow(alpha:shadowAlpha,fadeToRight:shadowOnRight),
                ),
              if(angle<math.pi*0.497)
                Positioned(
                  left:leafRect.left,
                  top:leafRect.top,
                  width:leafRect.width,
                  height:leafRect.height,
                  child:Transform(
                    key:const ValueKey('spread-curl-leaf'),
                    alignment:leafAlign,
                    transform:Matrix4.identity()..setEntry(3,2,perspective)..rotateY(leafRotate),
                    child:Stack(
                      fit:StackFit.passthrough,
                      children:[
                        leafChild,
                        if(shadeAlpha>0.004)
                          Positioned.fill(child:ColoredBox(color:Colors.black.withValues(alpha:shadeAlpha))),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      }
      final alignment=right?Alignment.centerRight:Alignment.centerLeft;
      final angle=p*(math.pi*0.498);
      final perspective=math.min(0.0011,0.38/math.max(240.0,outgoingSize.width));
      final shadeAlpha=0.22*math.sin(angle);
      final creaseAlpha=0.26*(1.0-p);
      return SizedBox.fromSize(
        size:transitionSize,
        child:Stack(
          clipBehavior:Clip.none,
          children:[
            _inLayer!,
            if(creaseAlpha>0.004)
              Positioned(
                left:right?null:0,
                right:right?0:null,
                top:0,
                bottom:0,
                width:math.min(28.0,transitionSize.width),
                child:_spineShadow(alpha:creaseAlpha,fadeToRight:!right),
              ),
            if(p<0.998)
              Center(
                child:SizedBox.fromSize(
                  size:outgoingSize,
                  child:Transform(
                    key:const ValueKey('single-curl-leaf'),
                    alignment:alignment,
                    transform:Matrix4.identity()..setEntry(3,2,perspective)..rotateY(sign*angle),
                    child:Stack(
                      fit:StackFit.passthrough,
                      children:[
                        _outPageContent!,
                        if(shadeAlpha>0.004)
                          Positioned.fill(child:ColoredBox(color:Colors.black.withValues(alpha:shadeAlpha))),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    });
  }
  Widget _buildViewportArea(BuildContext context, BoxConstraints size) {
    final newSize=Size(size.maxWidth,size.maxHeight);final newSpread=doublePage(newSize);
    if(viewport!=newSize||spread!=newSpread){viewport=newSize;spread=newSpread;if(manifest!=null&&!loading&&!turning&&!isScroll){WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)reportAction(context,()async{await prepare();if(mounted)setState((){});_prefetchAdjacent();});});}}
    if(loading){
      return const Center(child:CircularProgressIndicator());
    }
    if(error!=null){
      return Center(child:Padding(padding:const EdgeInsets.all(32),child:Column(mainAxisSize:MainAxisSize.min,children:[Text(error!),TextButton(onPressed:()=>load(),child:const Text('다시 시도'))])));
    }
    if(isScroll){
      return GestureDetector(behavior:HitTestBehavior.translucent,onTap:toggleChrome,child:_buildScrollBody());
    }
    return GestureDetector(
      behavior:HitTestBehavior.opaque,
      onTapUp:(d){
        if(loading||_preparingTurn)return;
        final bounds=Rect.fromCenter(center:Offset(viewport.width/2,viewport.height/2),width:contentSize.width,height:contentSize.height);
        final x=d.localPosition.dx/viewport.width;
        if(!bounds.contains(d.localPosition)||(x>=.35&&x<=.65)){
          if(turning&&!dragging){_commitTurnImmediately();setState((){});}
          toggleChrome();
        }else{
          beginTurn((x<.35?-1:1)*(activeSettings.direction=='rtl'?-1:1));
        }
      },
      onHorizontalDragStart:(_){
        if(turning&&!_preparingTurn&&!dragging){_commitTurnImmediately();setState((){});}
        drag=0;dragging=false;dragLocked=turning;deferredDrag=false;
      },
      onHorizontalDragUpdate:(d){
        if(loading||dragLocked)return;
        final distance=math.max(180,viewport.width*(spread ? .45 : .75));
        final movement=d.primaryDelta??0;
        if(movement==0)return;
        final physical=movement<0?1:-1;
        final direction=physical*(activeSettings.direction=='rtl'?-1:1);
        // Boundary and motion-free gestures commit only once, on release.
        final boundary=!turning&&(direction>0
          ? index+count>=total&&(!isText||textPage+1>=textTotal)
          : index==0&&(!isText||textPage==0));
        if(deferredDrag||boundary||activeSettings.transition=='none'||MediaQuery.of(context).disableAnimations){
          deferredDrag=true;dragging=true;
          drag=(drag-movement/distance).clamp(-1.0,1.0);
        }else if(!turning){
          drag=(movement.abs()/distance).clamp(0.0,1.0);
          dragging=true;
          // Backward page dimensions may load before turning becomes ready.
          dragLocked=true;
          final pending=beginTurn(direction,interactive:true);
          if(turning&&!_preparingTurn)dragLocked=false;
          pending.whenComplete(()=>dragLocked=false);
        }else if(dragging){
          final physical=(activeSettings.direction=='rtl'?-1:1)*delta;
          drag=(drag-movement*physical/distance).clamp(0.0,1.0);
          if(incoming!=null)animation.value=drag;
        }
      },
      onHorizontalDragEnd:(details)async{
        try{
          while(mounted&&dragLocked){await Future<void>.delayed(const Duration(milliseconds:16));}
          if(!mounted)return;
          if(turning&&dragging){
            while(mounted&&incoming==null&&turning){await Future<void>.delayed(const Duration(milliseconds:16));}
            if(mounted&&turning){
              final physical=(activeSettings.direction=='rtl'?-1:1)*delta;
              final flickCommit=((details.primaryVelocity??0)*-physical)>420&&drag>0.04;
              await settle(drag>=.22||flickCommit);
            }
          }else if(dragging&&drag.abs()>=.22){
            await beginTurn((drag>0?1:-1)*(activeSettings.direction=='rtl'?-1:1));
          }
        }finally{dragging=false;drag=0;dragLocked=false;deferredDrag=false;}
      },
      onHorizontalDragCancel:()async{
        try{
          while(mounted&&(dragLocked||(turning&&incoming==null))){await Future<void>.delayed(const Duration(milliseconds:16));}
          if(mounted&&turning&&dragging)await settle(false);
        }finally{dragging=false;drag=0;dragLocked=false;deferredDrag=false;}
      },
      child:Center(child:animatedFrame()),
    );
  }

  Widget _buildTopBar(BuildContext context, {bool pinned = false}) {
    final c = KameColors.of(context);
    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Container(
            margin: EdgeInsets.fromLTRB(12, 8, 12, pinned ? 6 : 0),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: c.surface.withValues(alpha: pinned ? 0.96 : 0.9),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: c.line),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x260B1928),
                  blurRadius: 18,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                TextButton(
                  onPressed: () async {
                    if (turning && !_preparingTurn) {
                      _commitTurnImmediately(scheduleSave: false, prefetch: false);
                    }
                    await save();
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('‹ 서재'),
                ),
                Expanded(
                  child: Text(
                    book.title,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: showSettings,
                  child: const Text('읽기 설정'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context, {bool pinned = false}) {
    final c = KameColors.of(context);
    return SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Container(
            margin: EdgeInsets.fromLTRB(12, pinned ? 6 : 0, 12, pinned ? 8 : 10),
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            decoration: BoxDecoration(
              color: c.surface.withValues(alpha: pinned ? 0.96 : 0.92),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: c.line),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x2E0B1928),
                  blurRadius: 22,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Slider(
                  value: (isScroll && isSingleText)
                      ? (dragSeek ?? ((_scrollAtBottom ? 1.0 : offset) * 1000)).clamp(0.0, 1000.0)
                      : (dragSeek ?? (!isScroll && textSeek ? textPage : index).toDouble())
                          .clamp(0, math.max(1, seekTotal - 1).toDouble()),
                  max: (isScroll && isSingleText)
                      ? 1000.0
                      : math.max(1, seekTotal - 1).toDouble(),
                  label: (isScroll && isSingleText)
                      ? '${((dragSeek ?? ((_scrollAtBottom ? 1.0 : offset) * 1000)) / 10).round()}%'
                      : '${(dragSeek ?? (!isScroll && textSeek ? textPage : index)).round() + 1}',
                  onChanged: seekTotal <= 1
                      ? null
                      : (v) {
                          resetTimer();
                          setState(() => dragSeek = v);
                        },
                  onChangeEnd: finishSeek,
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    TextButton(
                      onPressed: () => chapter(-1),
                      child: const Text('‹ 이전화'),
                    ),
                    TextButton(
                      onPressed: () => chapter(1),
                      child: const Text('다음화 ›'),
                    ),
                    if (isScroll)
                      TextButton(
                        onPressed: () async {
                          a.settings.setBookSetting(
                            book,
                            'transition',
                            lastPagedTransition,
                          );
                          spread = doublePage(viewport);
                          await prepare();
                          await a.saveSettings();
                          if (mounted) setState(() {});
                          _prefetchAdjacent();
                          resetTimer();
                        },
                        child: const Text('페이지로 보기'),
                      )
                    else
                      TextButton(
                        onPressed: () async {
                          if (turning && !_preparingTurn) {
                            _commitTurnImmediately(scheduleSave: false, prefetch: false);
                          }
                          a.settings.setBookSetting(
                            book,
                            'spread',
                            spread ? 'single' : 'double',
                          );
                          spread = !spread;
                          await prepare();
                          await a.saveSettings();
                          if (mounted) setState(() {});
                          _prefetchAdjacent();
                          resetTimer();
                        },
                        child: Text(spreadLabel),
                      ),
                    if (!isScroll && spread && !isText)
                      TextButton(
                        style: TextButton.styleFrom(
                          backgroundColor: c.soft,
                          foregroundColor: c.blue,
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                        ),
                        onPressed: shiftSpread,
                        child: const Text('짝 맞추기'),
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: c.surface2,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: c.line),
                      ),
                      child: Text(
                        dragSeek != null
                            ? (isScroll && isSingleText
                                ? '${(dragSeek! / 10).round()}%'
                                : '${dragSeek!.round() + 1} / $seekTotal쪽')
                            : isScroll
                                ? (isSingleText
                                    ? '${((_scrollAtBottom ? 1.0 : offset) * 100).round()}%'
                                    : '${index + 1} / $total쪽')
                                : isText
                                    ? '${index + 1}/$total · ${textPage + 1}/$textTotal쪽'
                                    : '${index + 1}${count == 2 ? '–${index + 2}' : ''} / $total쪽',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) async {
          if (didPop) return;
          if (turning && !_preparingTurn) {
            _commitTurnImmediately(scheduleSave: false, prefetch: false);
          }
          await save();
          if (context.mounted) Navigator.of(context).pop();
        },
        child: Scaffold(
          body: alwaysShowChrome
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTopBar(context, pinned: true),
                    Expanded(
                      child: LayoutBuilder(builder: _buildViewportArea),
                    ),
                    if (manifest != null) _buildBottomBar(context, pinned: true),
                  ],
                )
              : LayoutBuilder(
                  builder: (context, size) {
                    final contentArea = _buildViewportArea(context, size);
                    return Stack(
                      children: [
                        Positioned.fill(child: contentArea),
                        if (chrome)
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: _buildTopBar(context),
                          ),
                        if (chrome && manifest != null)
                          Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            child: _buildBottomBar(context),
                          ),
                      ],
                    );
                  },
                ),
        ),
      );
}

class _RectClipper extends CustomClipper<Rect> {
  final Rect rect;
  const _RectClipper(this.rect);
  @override
  Rect getClip(Size size) => rect;
  @override
  bool shouldReclip(_RectClipper oldClipper) => oldClipper.rect != rect;
}
