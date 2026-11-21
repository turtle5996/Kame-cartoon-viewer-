"""Real HTTP tests with a private temporary library/database; never uses the user's books."""
import threading
import base64, json, os, pathlib, shutil, socket, sqlite3, subprocess, tempfile, time, urllib.request, urllib.error, http.cookiejar, zipfile
ROOT = pathlib.Path(__file__).resolve().parents[1]
BINARY = pathlib.Path(os.environ.get('KAME_TEST_BINARY', ROOT/'target/debug/kame'))

def client(): return urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
def request(c, base, path, method='GET', body=None, expected=200, raw=False):
    r=urllib.request.Request(base+'/api'+path, data=json.dumps(body).encode() if body is not None else None, method=method, headers={'Content-Type':'application/json'})
    try:
        with c.open(r) as f: status=f.status; data=f.read()
    except urllib.error.HTTPError as e: status=e.code; data=e.read()
    assert status==expected,(path,status,data[:200])
    return data if raw else json.loads(data)

with tempfile.TemporaryDirectory(prefix='kame-test-') as tmp:
    root=pathlib.Path(tmp); books=root/'books'; books.mkdir(); data=root/'data'; data.mkdir()
    extra=root/'mounts'/'extra';extra.mkdir(parents=True)
    (extra/'extra.txt').write_text('new library')
    png=base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=')
    (books/'Series').mkdir()
    with zipfile.ZipFile(books/'Series'/'test.cbz','w') as z:
        z.writestr('10.png',png);z.writestr('2.png',png);z.writestr('3.txt','한글 테스트'.encode('cp949'))
    (books/'novel.txt').write_text('첫 번째 문단\n두 번째 문단',encoding='utf-8')
    sock=socket.socket();sock.bind(('127.0.0.1',0));port=sock.getsockname()[1];sock.close();base=f'http://127.0.0.1:{port}'
    env={**os.environ,'KAME_DATA_DIR':str(data),'KAME_LIBRARY_ROOTS':str(books),'KAME_LIBRARY_MOUNTS':str(root/'mounts'),'KAME_WEB_DIR':str(ROOT/'web'),'KAME_LISTEN':f'127.0.0.1:{port}'}
    helper=root/'fake-smbclient'
    helper.write_text("""#!/usr/bin/env python3
import pathlib, sys
args=sys.argv[1:]
auth=pathlib.Path(args[args.index('-A')+1])
assert auth.stat().st_mode & 0o777 == 0o600
assert 'smb-secret' not in ' '.join(args)
text=auth.read_text()
if 'password = wrong' in text:
    print('smb-secret', file=sys.stderr)
    sys.exit(1)
if '-L' in args:
    print('Disk|Comics|Books\\nIPC|IPC$|Service')
else:
    if '-D' in args: assert args[args.index('-D')+1]=='nested/books'
    pathlib.Path('smb-book.txt').write_text('SMB staged book')
""")
    helper.chmod(0o700)
    env['KAME_SMBCLIENT_BIN']=str(helper)
    smb_sock=socket.socket();smb_sock.bind(('127.0.0.1',0));smb_sock.listen()
    smb_port=smb_sock.getsockname()[1]
    def accept_smb():
        try:
            while True:
                conn,_=smb_sock.accept();conn.close()
        except OSError: pass
    threading.Thread(target=accept_smb,daemon=True).start()
    def start():
        p=subprocess.Popen([str(BINARY)],env=env,stdout=subprocess.DEVNULL)
        for _ in range(60):
            try: request(client(),base,'/status');return p
            except urllib.error.URLError:time.sleep(.05)
        raise RuntimeError('server failed')
    p=start()
    try:
        anon=client();owner=client();friend=client()
        assert request(anon,base,'/status')['setup_required']
        request(anon,base,'/books',expected=401)
        request(owner,base,'/setup','POST',{'username':'owner','password':'test-password-long'})
        request(anon,base,'/setup','POST',{'username':'intruder','password':'test-password-long'},expected=400)
        request(owner,base,'/login','POST',{'username':'owner','password':'test-password-long','remember':True})
        request(owner,base,'/users','POST',{'username':'friend','password':'friend-password-long'})
        request(friend,base,'/login','POST',{'username':'friend','password':'friend-password-long'})
        request(friend,base,'/users',expected=403)
        request(friend,base,'/scan','POST',expected=403)
        assert request(owner,base,'/scan','POST')['count']==2
        request(friend,base,'/libraries','POST',{'name':'extra','path':str(extra)},expected=403)
        request(owner,base,'/libraries','POST',{'name':'bad','path':str(data)},expected=400)
        request(owner,base,'/libraries','POST',{'name':'missing','path':str(extra/'missing')},expected=400)
        request(owner,base,'/libraries','POST',{'name':'새 저장소','path':str(extra)})
        request(owner,base,'/libraries','POST',{'name':'duplicate','path':str(extra)},expected=400)
        assert request(owner,base,'/scan','POST')['count']==3
        prefs={'theme':'dark','spread':'auto','direction':'ltr','transition':'curl','font':19,'line':1.9,'fit':'screen','folderSettings':{'f:["Series"]':{'spread':'double','direction':'rtl','font':24}}}
        request(owner,base,'/settings','PUT',prefs)
        assert request(owner,base,'/settings')==prefs
        assert request(friend,base,'/settings')=={}
        large={'folderSettings':{f'b:{i}':{'spread':'double'} for i in range(1000)}}
        request(owner,base,'/settings','PUT',large)
        assert request(owner,base,'/settings')==large
        request(owner,base,'/settings','PUT',{'padding':'x'*131073},expected=413,raw=True)
        request(owner,base,'/settings','PUT',prefs)
        request(owner,base,'/settings','PUT',['invalid'],expected=400)
        rows=request(owner,base,'/books');book=next(b for b in rows if b['kind']=='archive');bid=book['id'];assert book['folder']==['Series']
        m=request(owner,base,'/books/'+bid);assert [x['name'] for x in m['pages']]==['2.png','3.txt','10.png']
        assert request(owner,base,f'/books/{bid}/pages/1',raw=True).decode()=='한글 테스트'
        request(anon,base,f'/books/{bid}/pages/0',expected=401)
        progress={'position':{'item':1,'offset':.42},'fraction':.52,'finished':False}
        request(owner,base,f'/books/{bid}/progress','PUT',progress)
        assert request(friend,base,'/books/'+bid)['position']['item']==0
        request(anon,base,f'/books/{bid}/progress','DELETE',expected=401)
        request(friend,base,f'/books/{bid}/progress','PUT',progress)
        request(owner,base,f'/books/{bid}/progress','DELETE')
        assert request(owner,base,'/books/'+bid)['position']['item']==0
        assert request(friend,base,'/books/'+bid)['position']==progress['position']
        request(owner,base,f'/books/{bid}/progress','PUT',progress)
        request(friend,base,'/progress/reset','POST',{'ids':[bid]})
        assert request(friend,base,'/books/'+bid)['position']['item']==0
        assert request(owner,base,'/books/'+bid)['position']==progress['position']
        request(owner,base,'/progress/reset','POST',{'ids':'bad'},expected=400)
        (books/'Series'/'test.cbz').rename(books/'renamed.zip')
        request(owner,base,'/scan','POST')
        assert request(owner,base,'/books/'+bid)['position']==progress['position']
        (books/'vanished.txt').write_text('temporary file',encoding='utf-8')
        assert request(owner,base,'/scan','POST')['count']==4
        assert request(owner,base,'/scan','POST')['count']==4
        vanished=next(b for b in request(owner,base,'/books') if b['title']=='vanished')
        (books/'vanished.txt').write_text('temporary file updated',encoding='utf-8')
        assert request(owner,base,'/scan','POST')['count']==4
        vanished_updated=next(b for b in request(owner,base,'/books') if b['title']=='vanished')
        assert vanished_updated['id']!=vanished['id']
        request(owner,base,f"/books/{vanished_updated['id']}/progress",'PUT',progress)
        (books/'vanished.txt').unlink()
        assert request(owner,base,'/scan','POST')['count']==3
        assert all(b['id']!=vanished_updated['id'] for b in request(owner,base,'/books'))
        request(owner,base,'/books/'+vanished_updated['id'],expected=400)
        (books/'renamed.zip').rename(books/'Series'/'test.cbz')
        with zipfile.ZipFile(books/'story.epub','w') as z:
            z.writestr('mimetype','application/epub+zip')
            z.writestr('META-INF/container.xml','<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
            z.writestr('OEBPS/content.opf','<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0"><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="cov" href="images/cover.png" media-type="image/png" properties="cover-image"/><item id="c1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/><item id="ill" href="images/ill.png" media-type="image/png"/></manifest><spine><itemref idref="c1"/></spine></package>')
            z.writestr('OEBPS/nav.xhtml','<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol><li><a href="text/ch1.xhtml">제1장 서막</a></li></ol></nav></body></html>')
            z.writestr('OEBPS/images/cover.png',png)
            z.writestr('OEBPS/images/ill.png',png)
            z.writestr('OEBPS/text/ch1.xhtml','<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>제1장</h1><p>첫 번째 <ruby>한국어<rt>루비</rt></ruby> 문단 &amp; 기호</p><img src="../images/ill.png"/><p>삽화 뒤 문단</p></body></html>')
        with zipfile.ZipFile(books/'locked.epub','w') as z:
            z.writestr('META-INF/encryption.xml','<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><EncryptedData xmlns="http://www.w3.org/2001/04/xmlenc#"><EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/></EncryptedData></encryption>')
            z.writestr('OEBPS/ch1.xhtml','<html><body>secret</body></html>')
        assert request(owner,base,'/scan','POST')['count']==5
        all_rows=request(owner,base,'/books')
        epub_book=next(b for b in all_rows if b['title']=='story')
        assert epub_book['kind']=='epub'
        em=request(owner,base,'/books/'+epub_book['id'])
        assert [(x['name'],x['kind']) for x in em['pages']]==[('표지','image'),('제1장 서막 (1)','text'),('제1장 서막 · 삽화','image'),('제1장 서막 (2)','text')]
        assert request(owner,base,f"/books/{epub_book['id']}/pages/0",raw=True)==png
        ch1_text=request(owner,base,f"/books/{epub_book['id']}/pages/1",raw=True).decode('utf-8')
        assert '첫 번째 한국어 문단 & 기호' in ch1_text and '루비' not in ch1_text
        assert request(owner,base,f"/books/{epub_book['id']}/pages/2",raw=True)==png
        assert request(owner,base,f"/books/{epub_book['id']}/pages/3",raw=True).decode('utf-8')=='삽화 뒤 문단'
        locked_book=next(b for b in all_rows if b['title']=='locked')
        drm_err=request(owner,base,'/books/'+locked_book['id'],expected=400)
        assert 'DRM' in drm_err['error']
        (books/'story.epub').unlink(); (books/'locked.epub').unlink()
        assert request(owner,base,'/scan','POST')['count']==3
        extra_missing=root/'mounts'/'extra_offline'
        shutil.move(str(extra),str(extra_missing))
        offline_scan=request(owner,base,'/scan','POST')
        assert offline_scan['count']==2 and any('extra' in e for e in offline_scan['errors'])
        assert any(b['title']=='extra' for b in request(owner,base,'/books'))
        shutil.move(str(extra_missing),str(extra))
        assert request(owner,base,'/scan','POST')['count']==3
        smb={'host':'127.0.0.1','port':smb_port,'username':'reader','password':'smb-secret','share':'Comics','subpath':'nested/books','name':'SMB 서재'}
        for endpoint in ('probe','shares','connect'):
            request(anon,base,'/smb/'+endpoint,'POST',smb,expected=401)
            request(friend,base,'/smb/'+endpoint,'POST',smb,expected=403)
        for host in ('bad;touch x','-bad','host/name','host\\name','host\nname','', '...', ':::', 'bad-.host'):
            request(owner,base,'/smb/probe','POST',{**smb,'host':host},expected=400)
        request(owner,base,'/smb/probe','POST',{**smb,'port':0},expected=400)
        assert request(owner,base,'/smb/probe','POST',smb)=={'ok':True,'host':'127.0.0.1','port':smb_port}
        assert request(owner,base,'/smb/shares','POST',smb)['shares']==['Comics']
        failure=request(owner,base,'/smb/shares','POST',{**smb,'password':'wrong'},expected=400)
        assert 'smb-secret' not in json.dumps(failure)
        assert request(owner,base,'/smb/shares','POST',{**smb,'username':'','password':''})['shares']==['Comics']
        for subpath in ('../escape','a/../../b','a;quit','/absolute','a\\b'):
            request(owner,base,'/smb/connect','POST',{**smb,'subpath':subpath},expected=400)
        linked=request(owner,base,'/smb/connect','POST',smb)
        request(owner,base,'/scan','POST')
        smb_book=next(b for b in request(owner,base,'/books') if b['title']=='smb-book')
        assert request(owner,base,f"/books/{smb_book['id']}/pages/0",raw=True)==b'SMB staged book'
        assert request(owner,base,'/smb/connect','POST',smb)['id']==linked['id']
        request(owner,base,'/smb/connect','POST',{**smb,'password':'wrong'},expected=400)
        assert request(owner,base,f"/books/{smb_book['id']}/pages/0",raw=True)==b'SMB staged book'
        assert not list(data.glob('.smb-*'))
        assert 'smb-secret' not in json.dumps(request(owner,base,'/libraries'))
        raw=request(owner,base,'/backup',raw=True);backup=root/'saved.sqlite';backup.write_bytes(raw);assert b'smb-secret' not in raw
        c=sqlite3.connect(backup);assert c.execute('PRAGMA integrity_check').fetchone()[0]=='ok';assert c.execute('SELECT count(*) FROM progress').fetchone()[0]==1;c.close()
        p.terminate();p.wait();p=start()
        assert any(r['name']=='새 저장소' for r in request(owner,base,'/libraries'))
        assert any(r.get('smb',{}).get('id')==linked['id'] for r in request(owner,base,'/libraries') if r.get('smb'))
        request(friend,base,'/smb/'+linked['id'],'DELETE',expected=403)
        request(owner,base,'/smb/'+linked['id'],'DELETE')
        assert not any(r.get('smb') for r in request(owner,base,'/libraries'))
        assert not next(b for b in request(owner,base,'/books') if b['id']==smb_book['id'])['available']
        assert list((data/'smb').glob('*/smb-book.txt'))
        assert not request(anon,base,'/status')['setup_required']
        assert request(owner,base,'/books/'+bid)['position']==progress['position']
        assert list((data/'backups').glob('*.sqlite'))
        uid=next(u['id'] for u in request(owner,base,'/users') if u['username']=='friend')
        request(owner,base,f'/users/{uid}','PUT',{'active':False})
        request(friend,base,'/books',expected=401)
        request(owner,base,'/sessions','DELETE');request(owner,base,'/books',expected=401)
        print('PASS: setup lock, auth/roles, accounts, CBZ/ZIP, natural order, Korean TXT, per-user progress/reset, rename/rescan, restart/session persistence, SQLite backup, revocation, SMB probe/shares/connect/auth/refresh/removal')
    finally:p.terminate();p.wait();smb_sock.close()
