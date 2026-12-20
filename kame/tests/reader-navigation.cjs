const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(require('node:path').join(__dirname, '../web/app.js'), 'utf8');
// Exercise the real layout predicate independently of navigation's two-page stub.
const layout = vm.createContext({settings:{spread:'auto'},innerWidth:0,innerHeight:0});
vm.runInContext(source.slice(source.indexOf('function bookSettingKey('), source.indexOf('function theme()')), layout);
vm.runInContext(source.slice(source.indexOf('function isDouble()'), source.indexOf('let chromeTimer;')), layout);
for (const [width, height] of [[844,390],[1200,800],[900,1200],[390,844],[800,800]]) {
  layout.innerWidth = width;
  layout.innerHeight = height;
  for (const spread of ['auto','single','double']) {
    layout.settings.spread = spread;
    assert.equal(layout.isDouble(), spread === 'double' || (spread === 'auto' && width > height),
      `${spread} spread at ${width}x${height}`);
  }
}
const scopes = vm.createContext({settings:{theme:'light',spread:'auto',direction:'ltr',transition:'curl',font:19,line:1.9,folderSettings:{}},reader:null});
vm.runInContext(source.slice(source.indexOf('function bookSettingKey('), source.indexOf('function theme()')), scopes);
const a={id:'a',folder:['만화','작품']}, a2={id:'a2',folder:['만화','작품']}, b={id:'b',folder:['다른']}, root={id:'root',folder:[]};
assert.equal(scopes.bookSettingKey(a),'f:["만화","작품"]');
assert.equal(scopes.bookSettingKey(root),'b:root');
scopes.reader=a;scopes.setBookSetting('direction','rtl');scopes.setBookSetting('spread','double');
assert.equal(scopes.settings.direction,'ltr');
scopes.reader=a2;assert.equal(scopes.activeSettings().direction,'rtl');
scopes.reader=b;assert.equal(scopes.activeSettings().spread,'auto');
scopes.reader=root;scopes.setBookSetting('font',25);assert.equal(scopes.activeSettings().font,25);
scopes.settings.theme='dark';scopes.reader=a;assert.equal(scopes.activeSettings().theme,'dark');
scopes.clearBookOverride();assert.equal(scopes.activeSettings().direction,'ltr');
assert.equal(scopes.settings.folderSettings['b:root'].font,25);
assert.equal(scopes.cleanFolderSettings({'f:["x"]':{theme:'dark',fit:'width',font:50,line:9,transition:'slide'}})['f:["x"]'].font,32);
assert.equal(scopes.cleanFolderSettings({'f:["wt"]':{transition:'scroll'}})['f:["wt"]'].transition,'scroll');
assert.equal(scopes.cleanFolderSettings({'f:["bad"]':{transition:'invalid'}})['f:["bad"]'],undefined);

const scrollCtx = vm.createContext({
  settings: { theme: 'light', spread: 'double', direction: 'ltr', transition: 'curl', font: 19, line: 1.9,
    folderSettings: { 'f:["웹툰"]': { transition: 'scroll' } } },
  reader: { id: 'w1', folder: ['웹툰'], pages: [{ kind: 'image' }, { kind: 'image' }, { kind: 'image' }, { kind: 'image' }],
    item: 1, offset: 0, imageCount: 1, scrollAtBottom: false },
  innerWidth: 1200, innerHeight: 800,
  $: (() => {
    const els = {
      '#counter': { textContent: '' },
      '#seek': { value: 0 },
      '#spread': { hidden: false },
      '#shiftSpread': { hidden: false },
      '#scrollModeToggle': { hidden: true },
    };
    return (sel) => els[sel] || null;
  })(),
});
vm.runInContext(source.slice(source.indexOf('function bookSettingKey('), source.indexOf('function theme()')), scrollCtx);
vm.runInContext(source.slice(source.indexOf('function isScroll()'), source.indexOf('let chromeTimer;')), scrollCtx);
vm.runInContext(source.slice(source.indexOf('function fraction()'), source.indexOf('function scheduleSave()')), scrollCtx);
assert.equal(scrollCtx.isScroll(), true);
assert.equal(scrollCtx.fraction(), 1.5 / 4);
scrollCtx.updateCounter();
assert.equal(scrollCtx.$('#counter').textContent, '2 / 4쪽');
assert.equal(scrollCtx.$('#spread').hidden, true);
assert.equal(scrollCtx.$('#shiftSpread').hidden, true);
assert.equal(scrollCtx.$('#scrollModeToggle').hidden, false);
scrollCtx.reader.scrollAtBottom = true;
assert.equal(scrollCtx.fraction(), 1);
scrollCtx.reader = { id: 'txt1', folder: ['웹툰'], pages: [{ kind: 'text' }], item: 0, offset: 0.42, scrollFrac: 0.42, scrollAtBottom: false };
assert.equal(scrollCtx.fraction(), 0.42);
scrollCtx.updateCounter();
assert.equal(scrollCtx.$('#counter').textContent, '42%');
scrollCtx.reader = { id: 'pdf1', folder: ['웹툰'], pdf: { numPages: 5 }, pdfPage: 3, scrollAtBottom: false };
assert.equal(scrollCtx.fraction(), 2.5 / 5);
scrollCtx.updateCounter();
assert.equal(scrollCtx.$('#counter').textContent, '3 / 5쪽');
scrollCtx.reader = { id: 'manga', folder: ['일반만화'], pages: [{ kind: 'image' }, { kind: 'image' }], item: 0, imageCount: 2 };
assert.equal(scrollCtx.isScroll(), false);
scrollCtx.updateCounter();
assert.equal(scrollCtx.$('#spread').hidden, false);
assert.equal(scrollCtx.$('#shiftSpread').hidden, false);
assert.equal(scrollCtx.$('#scrollModeToggle').hidden, true);
console.log('PASS: scroll mode setting preservation, isScroll, fraction, counter, and HUD toggle visibility');

assert.equal(scopes.cleanFolderSettings({ 'f:["x"]': { alwaysShowChrome: true } })['f:["x"]'].alwaysShowChrome, true);
assert.equal(scopes.cleanFolderSettings({ 'f:["x"]': { alwaysShowChrome: 'yes' } })['f:["x"]'], undefined);
{
  const classes = new Set();
  const header = { inert: true }, footer = { inert: true };
  let timers = [], cleared = 0;
  const shell = {
    classList: { toggle(name, force) { if (force) classes.add(name); else classes.delete(name); } },
    querySelectorAll: () => [header, footer],
    matches: () => false,
  };
  const chromeCtx = vm.createContext({
    settings: { alwaysShowChrome: false, folderSettings: { 'f:["pinned"]': { alwaysShowChrome: true } } },
    reader: { id: 'p', folder: ['pinned'] },
    $: (s) => (s === '.reader' ? shell : null),
    setTimeout: (fn, ms) => { timers.push({ fn, ms }); return timers.length; },
    clearTimeout: () => { cleared++; },
  });
  vm.runInContext(source.slice(source.indexOf('function bookSettingKey('), source.indexOf('function theme()')), chromeCtx);
  vm.runInContext(source.slice(source.indexOf('let chromeTimer;'), source.indexOf('function drawReader()')), chromeCtx);
  chromeCtx.showReaderChrome(false);
  assert.equal(classes.has('chrome-pinned'), true);
  assert.equal(classes.has('chrome-visible'), true);
  assert.equal(header.inert, false);
  assert.equal(footer.inert, false);
  assert.equal(timers.length, 0);
  chromeCtx.reader = { id: 'auto', folder: ['other'] };
  chromeCtx.showReaderChrome(false);
  assert.equal(classes.has('chrome-pinned'), false);
  assert.equal(classes.has('chrome-visible'), false);
  assert.equal(header.inert, true);
  chromeCtx.showReaderChrome(true);
  assert.equal(classes.has('chrome-visible'), true);
  assert.equal(timers.length, 1);
  assert.equal(timers[0].ms, 3000);
  timers[0].fn();
  assert.equal(classes.has('chrome-visible'), false);
  assert.ok(cleared > 0);
  console.log('PASS: alwaysShowChrome pinned mode vs tap-to-toggle auto-hide');
}

assert.ok(source.includes('function openLicensesDialog('));
assert.ok(source.includes('openLicensesFooter'));
assert.ok(source.includes('openLicensesSettings'));
assert.ok(source.includes('vendor/PDFJS-LICENSE'));
console.log('PASS: web legal footer and open-source license modal hooks present');

{
  const finCtx = vm.createContext({});
  vm.runInContext(source.slice(source.indexOf('function finishedEntries('), source.indexOf('function renderHome()')), finCtx);
  const sample = [
    { id: 'd1', title: '1화', folder: ['만화', '드래곤볼'], kind: 'archive', available: true, finished: true },
    { id: 'd2', title: '2화', folder: ['만화', '드래곤볼'], kind: 'archive', available: true, finished: false },
    { id: 's2', title: '2화', folder: ['만화', '슬램덩크'], kind: 'archive', available: true, finished: true },
    { id: 's1', title: '1화', folder: ['만화', '슬램덩크'], kind: 'archive', available: true, finished: true },
    { id: 'r1', title: '단편', folder: [], kind: 'txt', available: true, finished: true },
    { id: 'r2', title: '미완단편', folder: [], kind: 'txt', available: true, finished: false },
  ];
  const res = finCtx.finishedEntries(sample, '');
  assert.equal(res.folders.length, 1);
  assert.equal(res.folders[0].name, '슬램덩크');
  assert.equal(res.folders[0].parent, '만화');
  assert.equal(res.folders[0].items.length, 2);
  assert.equal(res.folders[0].coverBook.id, 's1');
  assert.deepEqual(Array.from(res.rootBooks, (b) => b.id), ['r1']);
  // Searching "1화" must NOT show partially completed "드래곤볼"
  const q1 = finCtx.finishedEntries(sample, '1화');
  assert.equal(q1.folders.length, 1);
  assert.equal(q1.folders[0].name, '슬램덩크');
  assert.equal(q1.rootBooks.length, 0);
  const qNone = finCtx.finishedEntries(sample, '드래곤볼');
  assert.equal(qNone.folders.length, 0);
  console.log('PASS: finished view requires 100% folder completion and handles root books/search');
}


let opened = [], saved = 0, drawn = 0;
const context = vm.createContext({
  books: [
    {id:'10',title:'10화',folder:['A'],available:true},
    {id:'2',title:'2화',folder:['A'],available:true},
    {id:'1',title:'1화',folder:['A'],available:true},
    {id:'other',title:'3화',folder:['B'],available:true},
  ],
  reader: null, chromeTimer:null,
  cancelPageTransition:()=>{}, beginPageTransition:()=>null, finishPageTransition:()=>{},
  clearTimeout, toast:()=>{}, isDouble:()=>true,
  persist:async()=>{saved++;}, openBook:async(id,start)=>{opened.push([id,start]);},
  renderPage:()=>{drawn++;}, syncTextAnchor:()=>{}, updateCounter:()=>{},scheduleSave:()=>{},
  $:()=>({style:{}}),
});
vm.runInContext(source.slice(source.indexOf('function bookSettingKey('), source.indexOf('function theme()')), context);
vm.runInContext(source.slice(source.indexOf('let changingChapter ='), source.indexOf('function fraction()')),context);
(async()=>{
  context.reader={id:'2',pages:[{kind:'image'},{kind:'image'}],item:0,imageCount:2};
  assert.equal(context.adjacentChapter(1).id,'10');
  assert.equal(context.adjacentChapter(-1).id,'1');
  await context.changeChapter(1);assert.deepEqual(opened.pop(),['10',true]);assert.equal(saved,1);
  context.turn(1);context.turn(1);await new Promise(setImmediate);assert.equal(opened.length,1);opened=[];
  context.reader={id:'10',pages:[{kind:'image'}],item:0,imageCount:1};
  context.turn(1);await new Promise(setImmediate);assert.equal(opened.length,0);
  context.reader={id:'1',pdf:{numPages:4,destroy:async()=>{}},pdfPage:3};
  context.turn(1);await new Promise(setImmediate);assert.deepEqual(opened.pop(),['2',true]);
  context.reader={id:'1',pages:[{kind:'text'}],item:0,textPage:0,textTotal:2,textStep:100};
  context.turn(1);assert.equal(context.reader.textPage,1);assert.equal(opened.length,0);
  context.turn(1);await new Promise(setImmediate);assert.deepEqual(opened.pop(),['2',true]);
  context.reader={id:'1',pages:[{kind:'image'},{kind:'image'},{kind:'image'}],item:0,imageCount:2};
  context.turn(1);assert.equal(context.reader.item,2);assert.equal(drawn,1);
  // Exercise each mode through real turn(), including in-item TXT and chapter boundaries.
  for (const mode of ['none','slide','curl']) {
    let captures = 0, finishes = 0, renders = 0;
    context.settings = {transition:mode,direction:'ltr'};
    context.beginPageTransition = () => { captures++; return mode === 'none' ? null : {mode}; };
    context.finishPageTransition = () => { finishes++; };
    context.renderPage = () => { renders++; };
    context.reader={id:'1',pages:[{kind:'image'},{kind:'image'},{kind:'image'}],item:0,imageCount:2};
    context.turn(1); assert.equal(context.reader.item,2);
    context.turn(-1); assert.equal(context.reader.item,1);
    context.reader={id:'1',pdf:{numPages:6},pdfPage:1};
    context.turn(1); assert.equal(context.reader.pdfPage,3);
    context.turn(-1); assert.equal(context.reader.pdfPage,1);
    context.reader={id:'1',pages:[{kind:'text'},{kind:'image'}],item:0,textPage:0,textTotal:2,textStep:100};
    context.turn(1); assert.equal(context.reader.textPage,1);
    context.turn(-1); assert.equal(context.reader.textPage,0);
    context.turn(1); context.turn(1); assert.equal(context.reader.item,1);
    assert.equal(captures,8); assert.equal(finishes,3); assert.equal(renders,5);
    context.turn(1); await new Promise(setImmediate); assert.deepEqual(opened.pop(),['2',true]);
  }
  console.log('PASS: orientation-based auto spread, square viewport single page, explicit spread overrides, natural chapter order, same-folder scope, saved progress, first-page opening, duplicate navigation guard, image/PDF/TXT end transitions, normal page turn');
})();

// Test the actual overlay lifecycle without a browser or external DOM package.
const layers = [];
function node() {
  return {style:{setProperty(){}}, classList:{add(){}}, setAttribute(){}, append(){},
    querySelectorAll(){return [];}, querySelector(){return {};},
    getBoundingClientRect(){return {left:0,top:0,width:800,height:600};},
    before(n){layers.push(n);}, remove(){this.removed=true;},
    animate(frames,options){this.frames=frames;this.options=options;return {cancel(){},pause(){},play(){}};}};
}
const canvas=node(); canvas.style.visibility=''; canvas.parentElement={append(n){layers.push(n);}};
const fx=vm.createContext({settings:{transition:'slide',direction:'ltr'},
  $:()=>canvas, document:{createElement:node},window:{matchMedia:()=>({matches:false})},
  setTimeout:()=>1,clearTimeout,isDouble:()=>false});
vm.runInContext(source.slice(source.indexOf('function bookSettingKey('), source.indexOf('function theme()')), fx);
vm.runInContext(source.slice(source.indexOf('let pageTransition ='),source.indexOf('async function renderPage(')),fx);
for (const mode of ['none','slide','curl']) for (const direction of ['ltr','rtl']) for (const delta of [-1,1]) {
  fx.settings={transition:mode,direction};
  const t=fx.beginPageTransition(delta);
  if(mode==='none'){assert.equal(t,null);continue;}
  assert.equal(t.sign,(delta>0?-1:1)*(direction==='rtl'?-1:1));
  fx.finishPageTransition(t);
  assert.equal(t.layers.length,2);
  assert.equal(t.layers[0].options.duration,mode==='slide'?260:340);
  const next=fx.beginPageTransition(delta);
  assert.ok(t.layers.every(n=>n.removed),'rapid turn removes both old layers');
  fx.cancelPageTransition(); assert.ok(next.layers.every(n=>n.removed));
  assert.equal(canvas.style.visibility,'');
}
fx.window.matchMedia=()=>({matches:true});
assert.equal(fx.beginPageTransition(1),null);
console.log('PASS: transition modes, LTR/RTL next/previous, overlay replacement, visibility restoration, reduced motion');

let bitmapCopies=0;
const bitmap={tagName:'CANVAS',width:1200,height:1600};
const copiedBitmap={style:{setProperty(){}},removeAttribute(){},getContext(){return {drawImage(input){assert.equal(input,bitmap);bitmapCopies++;}};}};
const wrapper={...node(),querySelectorAll:()=>[bitmap],cloneNode(){return {...node(),removeAttribute(){},querySelectorAll:()=>[copiedBitmap]};}};
fx.getComputedStyle=()=>[];
canvas.querySelectorAll=()=>[wrapper];
fx.snapshotPage(canvas);
assert.equal(bitmapCopies,1);
assert.equal(copiedBitmap.width,1200);assert.equal(copiedBitmap.height,1600);
console.log('PASS: PDF snapshot copies canvas bitmap and backing dimensions');

// Spread geometry: fixed old half and half-width leaf, both physical directions.
canvas.querySelectorAll=()=>[];
fx.window.matchMedia=()=>({matches:false});
fx.isDouble=()=>true;
// Minimal DOM children support is sufficient for empty geometry snapshots.
const baseNode=node;
fx.document.createElement=()=>({...baseNode(),children:[]});
for (const direction of ['ltr','rtl']) for (const delta of [-1,1]) {
  fx.settings={transition:'curl',direction};
  const t=fx.beginPageTransition(delta);
  fx.finishPageTransition(t);
  const leaf=t.layers[2], stable=t.layers[3];
  assert.equal(leaf.style.width,'400px');
  assert.equal(leaf.style.left,t.sign<0?'400px':'0px');
  assert.equal(leaf.style.transformOrigin,t.sign<0?'left center':'right center');
  assert.equal(t.layers[0].style.left,t.sign<0?'-400px':'0px');
  assert.equal(stable.frames[1].offset,0.5,'old stationary half stays until leaf passes spine');
  assert.ok(leaf.frames[2].transform.includes(`${t.sign*115}deg`));
  fx.cancelPageTransition();
}

// Real turn() and transition state: preview, reverse scrub, release before render,
// commit/cancel for all three position formats, and pointercancel behavior.
let pending, saves=0;
fx.setTimeout=(callback)=>{pending=callback;return 1;};
fx.clearTimeout=()=>{pending=null;};
fx.scheduleSave=()=>{saves++;};
fx.changingChapter=false;
fx.changeChapter=()=>{throw Error('drag must not cross chapter boundary');};
fx.toast=()=>{};fx.syncTextAnchor=()=>{};fx.updateCounter=()=>{};
fx.renderPage=(t)=>{if(t) fx.finishPageTransition(t);};
vm.runInContext(source.slice(source.indexOf('function isSoloIndex('),source.indexOf('function adjacentChapter(')),fx);
vm.runInContext(source.slice(source.indexOf('function turn('),source.indexOf('function fraction()')),fx);
for (const mode of ['slide','curl']) for (const kind of ['image','pdf','text']) {
  const makeReader=()=>kind==='pdf'?{pdf:{numPages:8},pdfPage:1,pdfCount:2,pdfWide:new Map([[1,false]]),epoch:0}:
    {pages:Array.from({length:6},()=>({kind})),item:0,imageCount:2,
      textPage:0,textTotal:4,textStep:100,offset:0,epoch:0};
  const key=kind==='pdf'?'pdfPage':kind==='text'?'textPage':'item';
  fx.settings={transition:mode,direction:'ltr'};
  fx.reader=makeReader();
  const original=fx.reader[key];
  const originalWide=fx.reader.pdfWide;
  let t=fx.turn(1,true);
  assert.ok(t?.interactive);
  assert.notEqual(fx.reader[key],original,'target renders during preview');
  fx.scrubPageTransition(t,0.7);
  assert.equal(t.animations[0].currentTime,t.duration*0.7);
  fx.scrubPageTransition(t,0.1);
  assert.equal(t.animations[0].currentTime,t.duration*0.1,'finger may return toward start');
  fx.settlePageTransition(t,false); pending();
  assert.equal(fx.reader[key],original,'cancel restores position');
  if (kind==='pdf') {
    assert.equal(fx.reader.pdfWide,originalWide,'cancel preserves dimension cache reference');
    assert.equal(fx.reader.pdfCount,2,'cancel restores rendered PDF count');
  }
  assert.equal(canvas.style.visibility,'');
  t=fx.turn(1,true);fx.scrubPageTransition(t,0.4);
  fx.settlePageTransition(t,true);const target=fx.reader[key];pending();
  assert.equal(fx.reader[key],target,'commit retains target');
  assert.ok(t.layers.every(n=>n.removed));
}
fx.reader={pages:[{kind:'image'},{kind:'image'}],item:0,imageCount:1};
fx.settings={transition:'slide',direction:'rtl'};
const renderNow=fx.renderPage;fx.renderPage=()=>{};
const delayed=fx.turn(1,true);
fx.scrubPageTransition(delayed,0.6);fx.settlePageTransition(delayed,false);
assert.equal(delayed.ready,undefined);
fx.finishPageTransition(delayed);pending();
assert.equal(fx.reader.item,0,'release while loading rolls back when ready');
fx.renderPage=renderNow;

// Exercise installed pointer handlers, including capture, click suppression and cancellation.
const handlers={};
canvas.addEventListener=(name,handler)=>{handlers[name]=handler;};
canvas.setPointerCapture=()=>{};canvas.releasePointerCapture=()=>{};
fx.Date=Date;
vm.runInContext(source.slice(source.indexOf('  let pointerStart = null,'),source.indexOf('  area.addEventListener("click"')),fx);
function pointer(type,x,y=0){handlers[type]({type,clientX:x,clientY:y,isPrimary:true,button:0,pointerId:1,preventDefault(){}});}
fx.reader={pages:Array.from({length:6},()=>({kind:'image'})),item:0,imageCount:2};
fx.settings={transition:'curl',direction:'ltr'};
pointer('pointerdown',400);pointer('pointermove',280);
let drag=vm.runInContext('pageTransition',fx);
assert.ok(drag.progress>0 && drag.progress<1);
pointer('pointermove',395);assert.ok(drag.progress<0.22);
pointer('pointerup',395);pending();assert.equal(fx.reader.item,0);
pointer('pointerdown',400);pointer('pointermove',220);pointer('pointerup',220);pending();
assert.equal(fx.reader.item,2);
pointer('pointerdown',400);pointer('pointermove',220);pointer('pointercancel',220);pending();
assert.equal(fx.reader.item,2);
pointer('pointerdown',400);pointer('pointerup',400);
assert.equal(vm.runInContext('pageTransition',fx),null,'tap leaves automatic click navigation available');
fx.settings={transition:'scroll',direction:'ltr'};
const beforeScrollItem=fx.reader.item;
pointer('pointerdown',400);pointer('pointermove',200);pointer('pointerup',200);
assert.equal(vm.runInContext('pageTransition',fx),null,'scroll mode ignores horizontal swipe drag');
assert.equal(fx.reader.item,beforeScrollItem);
fx.settings={transition:'curl',direction:'ltr'};
console.log('PASS: center-spine spread leaf, stationary half, drag scrub/reversal, image/PDF/TXT commit/cancel, deferred render, pointer handlers');

// Tight union excludes canvas padding; asymmetric pages hinge at their real seam.
const rect = (left, top, width, height) => ({left,top,width,height});
const pageNode = r => ({...node(),getBoundingClientRect:()=>r,
  cloneNode:()=>({...node(),removeAttribute(){}})});
const tightPages = [pageNode(rect(120,80,240,420)),pageNode(rect(360,100,300,380))];
canvas.querySelectorAll=()=>tightPages;
const tight=fx.contentBounds(canvas);
assert.deepEqual(JSON.parse(JSON.stringify(tight)),{left:120,top:80,right:660,bottom:500,width:540,height:420});
const snap=fx.snapshotPage(canvas);
assert.equal(snap.style.left,'120px');assert.equal(snap.style.width,'540px');
for (const delta of [-1,1]) {
  const t=fx.beginPageTransition(delta,true);
  assert.equal(canvas.style.visibility,'','live underlay remains visible');
  assert.equal(t.animations[0].currentTime,0,'wait for decoded incoming before lifting');
  fx.finishPageTransition(t);
  const leaf=t.layers[2], stable=t.layers[3], incoming=t.layers[1];
  assert.equal(leaf.style.left,t.sign<0?'360px':'120px');
  assert.equal(leaf.style.width,t.sign<0?'300px':'240px');
  assert.equal(leaf.style.height,t.sign<0?'380px':'420px');
  assert.equal(incoming.style.zIndex,'4');assert.equal(stable.style.zIndex,'5');
  assert.equal(leaf.style.zIndex,'6');
  t.committed=true;fx.cancelPageTransition();
}
let decoded=[];
fx.Image=class {decode(){decoded.push(this.src);return Promise.resolve(this);}};
const cacheReader={id:'test',item:2,imageCount:2,pages:Array.from({length:8},()=>({kind:'image'}))};
fx.preloadAdjacentSpreads(cacheReader);
assert.deepEqual(decoded.map(url=>Number(url.split('/').pop())),[0,1,2,3,4,5]);
fx.preloadAdjacentSpreads(cacheReader);assert.equal(decoded.length,6,'reuse decoded image promises');

// coverSingle folder setting, backward canonical spread reconstruction, and shiftSpread().
assert.equal(scopes.cleanFolderSettings({'f:["x"]':{coverSingle:true}})['f:["x"]'].coverSingle,true);
assert.equal(scopes.cleanFolderSettings({'f:["x"]':{coverSingle:'bad'}})['f:["x"]'],undefined);
scopes.settings.coverSingle=false;
scopes.reader={id:'c1',folder:['단행본']};
scopes.setBookSetting('coverSingle',true);
assert.equal(scopes.settings.coverSingle,false);
assert.equal(scopes.activeSettings().coverSingle,true);

const pairWide = new Map([[0,false],[1,false],[2,true],[3,false],[4,false],[5,false],[6,false]]);
const pairPages = Array.from({length:7},()=>({kind:'image'}));
const canPair = (i) => pairPages[i]?.kind === 'image';
fx.settings = {transition:'none',direction:'ltr',coverSingle:true,folderSettings:{}};
fx.reader = {id:'p1',folder:[],pages:pairPages,item:0,imageCount:1,imageWide:pairWide,soloPages:new Set()};
const coverStarts = [];
for (let i=0;i<7;) {
  coverStarts.push(i);
  i += fx.spreadCountFor(fx.reader,i,7,pairWide,true,canPair);
}
assert.deepEqual(coverStarts,[0,1,2,3,5]);
for (let k=1;k<coverStarts.length;k++) {
  assert.equal(fx.previousSpreadIndex(fx.reader,coverStarts[k],7,pairWide,true,canPair),coverStarts[k-1]);
}

// shiftSpread() on a 2-page spread isolates current page & advances +1 even after a wide page.
fx.settings = {transition:'none',direction:'ltr',coverSingle:false,folderSettings:{}};
fx.reader = {id:'p2',folder:[],pages:pairPages,item:3,imageCount:2,imageWide:pairWide,soloPages:new Set()};
fx.shiftSpread();
assert.equal(fx.reader.item,4);
assert.ok(fx.reader.soloPages.has(3));
assert.equal(fx.spreadCountFor(fx.reader,4,7,pairWide,true,canPair),2);
assert.equal(fx.previousSpreadIndex(fx.reader,4,7,pairWide,true,canPair),3);
fx.reader.item = 3; fx.reader.imageCount = 1;
fx.shiftSpread();
assert.ok(!fx.reader.soloPages.has(3));
assert.equal(fx.spreadCountFor(fx.reader,3,7,pairWide,true,canPair),2);

// On page 0 with coverSingle=true, shiftSpread() cancels solo so page 0-1 pair together.
fx.settings = {transition:'none',direction:'ltr',coverSingle:true,folderSettings:{}};
fx.reader = {id:'p3',folder:[],pages:pairPages,item:0,imageCount:1,imageWide:pairWide,soloPages:new Set()};
fx.shiftSpread();
assert.equal(fx.reader.item,0);
assert.equal(fx.spreadCountFor(fx.reader,0,7,pairWide,true,canPair),2);
vm.runInContext(source.slice(source.indexOf('function readerPosition('),source.indexOf('async function persist(')),fx);
assert.deepEqual(JSON.parse(JSON.stringify(fx.readerPosition(fx.reader).soloPages)),[0]);
console.log('PASS: coverSingle folder setting, backward canonical spreads, and shiftSpread toggle');

assert.ok(!source.includes('canvas.style.visibility = "hidden"'));
assert.ok(source.includes('if (!transition) c.innerHTML'));
const styleCss = fs.readFileSync(require('node:path').join(__dirname,'../web/style.css'),'utf8');
assert.ok(!styleCss.match(/\.page-transition-layer \{[^}]*background: var/));
assert.ok(styleCss.includes('.page-transition-leaf > .page-transition-layer'));
// Two rendered .imagepage children must stay in center-spine spread curl even if isDouble() flipped during resize.
fx.isDouble = () => false;
fx.settings = { transition: 'curl', direction: 'rtl' };
{
  const t = fx.beginPageTransition(1, true);
  assert.equal(t.spread, true, 'two rendered imagepages always use center-spine spread curl');
  fx.finishPageTransition(t);
  const leaf = t.layers[2], stable = t.layers[3];
  assert.equal(leaf.style.left, '120px');
  assert.equal(leaf.style.width, '240px');
  assert.equal(leaf.style.transformOrigin, 'right center');
  assert.equal(stable.style.clipPath, 'inset(0 0 0 240px)');
  t.committed = true;
  fx.cancelPageTransition();
}
fx.isDouble = () => true;
console.log('PASS: tight asymmetric content bounds, exact leaf geometry, visible underlay order, adjacent decode cache');

// Render real image/PDF branches with dimension-aware media and a minimal DOM.
(async () => {
  let dimensions, preloaded, renderDone;
  const counter = {}, seek = {};
  const mediaNode = tag => ({tagName:tag.toUpperCase(),style:{},children:[],
    append(child){child.parentElement=this;this.children.push(child);},
    getContext(){return {};}});
  const area = {clientWidth:1000,clientHeight:800,children:[],className:'',
    classList:{contains:()=>area.className.includes('images')},
    append(child){child.parentElement=this;this.children.push(child);},
    set innerHTML(html){
      this.children=[];
      for (const match of html.matchAll(/src="(\d+)"/g)) {
        const wrap=mediaNode('div'), img=mediaNode('img');
        [img.naturalWidth,img.naturalHeight]=dimensions[Number(match[1])];
        img.decode=async()=>{};wrap.append(img);this.append(wrap);
      }
    },
    querySelectorAll(selector){
      if(selector===':scope > .imagepage') return this.children;
      const media=this.children.flatMap(w=>w.children);
      return selector==='img'?media.filter(m=>m.tagName==='IMG'):media;
    }};
  const render = vm.createContext({reader:null,devicePixelRatio:1,isDouble:()=>true,
    settings:{coverSingle:false,folderSettings:{}},
    $:s=>s==='#canvas'?area:s==='#counter'?counter:s==='#seek'?seek:null,
    document:{createElement:mediaNode},cancelPageTransition(){},beginPageTransition:()=>null,
    finishPageTransition(){},preloadAdjacentSpreads(){},scheduleSave(){},
    preloadImage:async(r,i)=>{preloaded.push(i);return {naturalWidth:dimensions[i][0],naturalHeight:dimensions[i][1]};},
    pageUrl:i=>String(i),escape:String,toast:e=>{throw Error(e);},
    changingChapter:false,changeChapter:()=>{throw Error('unexpected chapter change');}});
  vm.runInContext(source.slice(source.indexOf('function bookSettingKey('),source.indexOf('function theme()')),render);
  vm.runInContext(source.slice(source.indexOf('function isWideDimensions('),source.indexOf('function isDouble()')),render);
  vm.runInContext(source.slice(source.indexOf('function isSoloIndex('),source.indexOf('function adjacentChapter(')),render);
  vm.runInContext(source.slice(source.indexOf('async function renderPage('),source.indexOf('function syncTextAnchor()')),render);
  vm.runInContext(source.slice(source.indexOf('function turn('),source.indexOf('function scheduleSave()')),render);
  const realRender=render.renderPage;
  render.renderPage=(...args)=>(renderDone=realRender(...args));
  for (const [w,h,expected] of [[1600,800,true],[800,1200,false],[800,800,false],[800,0,false]])
    assert.equal(render.isWideDimensions(w,h),expected);
  for (const [sizes,count] of [ [[[1600,800],[800,1200]],1], [[[800,1200],[1600,800]],1], [[[800,1200],[800,1200]],2] ]) {
    dimensions=sizes;preloaded=[];
    render.reader={pages:sizes.map(()=>({kind:'image'})),item:0,epoch:0};
    await render.renderPage();
    assert.equal(render.reader.imageCount,count);assert.equal(area.children.length,count);
    assert.deepEqual(preloaded,sizes[0][0]>sizes[0][1]?[0]:[0,1]);
    if(count===1){render.turn(1);await renderDone;assert.equal(render.reader.item,1);}
  }
  const pdfReader=(sizes,page=1)=>({pdfPage:page,epoch:0,pdf:{numPages:sizes.length,
    getPage:async n=>({getViewport:({scale})=>({width:sizes[n-1][0]*scale,height:sizes[n-1][1]*scale}),
      render:()=>({promise:Promise.resolve()})})}});
  render.reader=pdfReader([[600,900],[600,900],[1600,800],[600,900]],3);
  await render.renderPage();
  assert.equal(render.reader.pdfCount,1);assert.equal(area.children.length,1);
  assert.equal(area.children[0].children[0].width,1000,'wide PDF uses full canvas width');
  assert.equal(counter.textContent,'3 / 4쪽');assert.equal(render.fraction(),0.75);
  render.turn(1);await renderDone;assert.equal(render.reader.pdfPage,4);
  render.turn(-1);await renderDone;assert.equal(render.reader.pdfPage,3);
  render.reader=pdfReader([[600,900],[1600,800],[600,900]]);
  await render.renderPage();assert.equal(render.reader.pdfCount,1);
  render.turn(1);await renderDone;assert.equal(render.reader.pdfPage,2);
  render.turn(1);await renderDone;assert.equal(render.reader.pdfPage,3);
  render.turn(-1);await renderDone;assert.equal(render.reader.pdfPage,2);
  render.turn(-1);await renderDone;assert.equal(render.reader.pdfPage,1);
  render.reader=pdfReader([[600,900],[600,900]]);
  await render.renderPage();assert.equal(render.reader.pdfCount,2);
  assert.equal(area.children.length,2);assert.equal(counter.textContent,'1–2 / 2쪽');
  assert.equal(render.fraction(),1);
  console.log('PASS: wide image/PDF isolation, portrait before wide, portrait pairs, full-width PDF, forward/backward PDF boundaries, counters and progress');
})().catch(error=>{console.error(error);process.exitCode=1;});
