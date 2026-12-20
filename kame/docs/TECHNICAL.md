# Kame 기술 구조

기준일 2026-11-20. 코드가 최종 기준이며 변경 시 이 문서도 갱신한다.

## 구성과 코드 위치

브라우저 `web/app.js` → 동일 출처 `/api/*` → Axum `src/main.rs` → SQLite 및 마운트된 책 파일. 정적 파일은 ServeDir, PDF는 로컬 PDF.js 렌더링. 프런트엔드 빌드 도구/Node 서버/React/Rust WASM은 없다.

| 파일 / 함수 | 담당 |
|---|---|
| src/main.rs: App / main / initialize | DB Mutex, roots RwLock, 환경변수, 라우팅, 시작 전 백업 |
| src/epub.rs: parse_epub / read_zip_bytes | DRM-free EPUB(EPUB 2/3) 파싱 — OPF spine·Nav/NCX 목차·표지·XHTML 텍스트/삽화 분할·DRM 감지 |
| user / admin / login / setup | 세션 인증, 관리자 권한, 초기 계정 |
| scan_sync / file_hash_with_buf / hash_miss / pages | 증분 `scan_cache`, 병렬 SHA-256 해싱, 자연 정렬 페이지 목록 |
| libraries / add_library / allowed_library | 저장소 목록·등록 및 경로 제한 |
| book / manifest / page_bytes / page | 경로 검증, 메타 응답, 파일 내용 전송 |
| save_progress / backup_file | 사용자별 진행도와 SQLite 백업 |
| web/app.js: home / renderHome | 폴더 계층, 검색, 화 목록, 표지, 이어 읽기 |
| renderSettings | 설정·사용자·저장소 UI |
| openBook / drawReader / renderPage / fitMedia | 파일 열기, PDF/TXT/이미지 렌더링, 비율 유지 |
| turn / adjacentChapter / changeChapter | 페이지 및 같은 폴더 화 이동, 연속 입력 잠금 |
| fraction / persist / scheduleSave | 진행도 계산과 저장 |
| showReaderChrome / readerSettings | 자동 숨김 도구 및 읽기 설정 |
| web/style.css | 테마·반응형·서재·뷰어 스타일 |
| web/index.html, web/logo.png, favicon/touch icons | 거북이 로고·파비콘·Apple Touch Icon 및 정적 엔트리 |
| LICENSE, THIRD-PARTY-NOTICES.md, web/vendor/PDFJS-LICENSE | MIT 라이선스 및 서드파티 고지(PDF.js·Rust·Docker 런타임), 웹/앱 설정·하단 라이선스 UI |
| tests/integration.py | 격리된 실제 HTTP 통합 테스트 |
| tests/reader-navigation.cjs | JS 탐색 함수의 VM 기반 경계 테스트 |
| scripts/restore.py | 중지된 서버 DB 복원, 무결성 검사·세션 해제 |

의존성: Axum 0.8, Tokio, rusqlite(bundled/backup), argon2, zip 2, sha2, encoding_rs, walkdir 등. 정확한 버전은 Cargo.lock. PDF.js 4.10.38과 라이선스가 web/vendor에 포함되어 있다.

## API

모두 `/api` 접두사. 오류 기본 형식 `{"error":"메시지"}`. 쿠키 세션 인증이며 일반 로그인 사용자는 전체 등록 서재를 공유한다. 사용자별 작품 접근 ACL은 미구현.

| Method / path | 권한·역할 |
|---|---|
| GET /status | 공개, 초기 관리자 설정 필요 여부 |
| POST /setup | 초기 관리자 생성, 기존 관리자 존재 시 거부 |
| POST /login | 로그인·remember |
| GET /me, POST /logout | 현재 계정·현재 세션 해제 |
| DELETE /sessions, PUT /password | 본인 전체 세션 해제·암호 변경 |
| GET, POST /users; PUT /users/{id} | 관리자 계정 목록·추가·활성 상태/암호 재설정 |
| GET, POST /libraries | 관리자 저장소 목록·등록. POST `{name,path}` |
| POST /smb/probe | 관리자, `{host,port?}` TCP 연결 확인(3초), `{ok,host,port}` |
| POST /smb/shares | 관리자, `{host,port?,username?,password?}` → `{shares:[공유 이름]}` |
| POST /smb/connect | 관리자, `{name,host,port?,share,subpath?,username?,password?}` 다운로드·등록/갱신 → `{ok,id,scan_required:true}` |
| DELETE /smb/{id} | 관리자, SMB 등록 해제·책 unavailable 처리. 로컬 사본과 진행도 보존 |
| POST /scan | 관리자 전체 등록 경로 스캔. 완료 응답 `{count,errors}` |
| GET /books | 로그인, 사용자 진행도 포함 서재 목록 |
| GET /books/{id} | 로그인, 페이지 목록·저장 위치·종류 |
| GET /books/{id}/pages/{index} | 로그인, 이미지/TXT/PDF 내용 |
| PUT /books/{id}/progress | 로그인, 본인 진행도 |
| DELETE /books/{id}/progress | 로그인, 본인의 해당 책 진행도 삭제. 반복 호출 가능 |
| POST /progress/reset | 로그인, `{ "ids": ["책 ID", ...] }` 목록의 본인 진행도를 한 트랜잭션에서 삭제 (최대 5000개) |
| PUT /books/{id}/cover | 관리자, 표지 페이지 지정 |
| GET, PUT /settings | 본인 JSON 설정 |
| GET /backup | 관리자, 일관된 SQLite 백업 다운로드 |

`/books` 주요 필드: id, title, kind, available, cover, fraction, finished, updated, folder(경로 컴포넌트 배열). kind는 archive/folder/epub/txt/pdf. 폴더는 DB 별도 엔티티가 아니라 파일 경로와 roots에서 유도한다.

진행도 요청 예:
```json
{"position":{"item":18,"offset":0,"pdfPage":1},"fraction":0.408,"finished":false}
```
item은 0 기반 파일/페이지 인덱스, pdfPage는 1 기반. TXT offset은 문자 위치 비율. 화면 크기 변경 시 글자 앵커를 이용해 복원한다. 같은 책을 여러 기기에서 읽으면 마지막 저장이 우선한다.

## SQLite와 보존

`KAME_DATA_DIR/kame.sqlite`, WAL, 외래키 사용. 현재 `user_version=1`; libraries 테이블 추가도 CREATE TABLE IF NOT EXISTS로 같은 버전에 들어 있다. 향후 구조 변경 시 기존 데이터 호환 및 버전 마이그레이션을 설계해야 한다.

| 테이블 | 주요 내용 |
|---|---|
| users | id, username(unique), password(hash), admin, active |
| sessions | token, user_id, expires |
| books | id(hash), title, path, kind, available, cover |
| progress | (user_id,book_id) 복합 키, position(JSON), fraction, finished, updated |
| settings | user_id, value(JSON) |
| libraries | path(PK), name; 설정에서 등록한 저장소 |
| smb_libraries | id(PK), path, host, port, share, subpath; 비밀번호·아이디 저장 안 함 |
| attempts | username, count, until; 로그인 실패 제한 |
| scan_cache | path(PK), kind, size, mtime, id; 증분 스캔 메타 캐시 (`user_version=1` 내 `IF NOT EXISTS`) |

- 기본 roots는 환경변수, 추가 roots는 DB에서 시작 시 로드한다.
- 파일/폴더 내용 기반 SHA-256 ID. 같은 내용 이동·이름 변경은 기존 진행도 유지, 중복 내용은 하나로 통합. 재압축/내용 변경은 새 ID 가능.
- 스캔은 접근 가능한 roots 안에서 사라진 항목(`records` 미포함·오류 미발생)을 `progress`와 함께 `books`·`scan_cache`에서 삭제하고, 찾은 항목을 upsert(같은 해시 이동·이름 변경 시 진행도 유지)한다. 오프라인(미연결) 저장소·하위 읽기 오류 경로·해제된 SMB 연결은 삭제하지 않는다.
- 시작 시 기존 DB를 SQLite backup API로 data/backups에 백업. 자동 보관 기간/삭제 정책은 없다.
- DB와 책 파일은 별도. 이미지 업데이트에서 데이터 볼륨을 보존해야 하며 `down -v`를 업데이트 절차에 넣지 않는다.

## 동시성·렌더링 주의점

- DB는 Arc<Mutex<Connection>>, roots는 Arc<RwLock<Vec<PathBuf>>>. 스캔은 spawn_blocking. roots 스냅샷을 DB 잠금 전에 얻어 잠금 순서 충돌을 피한다. 새 경로 추가는 roots write → DB 순서다.
- 서버·앱 스캔은 `scan_cache`로 크기·수정시각(`mtime`)과 폴더 하위 항목 메타 지문이 일치하는 기존 책을 재해싱 없이 건너뛰고, 신규·변경·이동 파일만 해싱한다(`scan_cache` 미스 시 서버는 2~4개 제한 스레드·256KB 버퍼 병렬 SHA-256 + `prepare_cached` 트랜잭션 일괄 반영, 앱은 `InputFileStream` + `ZipDecoder().decodeStream`으로 중앙 디렉터리만 읽어 페이지 목록/누락 표지만 추출하고 SQLite 단일 트랜잭션 일괄 커밋). 진행률 표시·동시 스캔 통제는 추가 검토 대상.
- renderPage는 reader identity와 epoch로 이전 비동기 렌더 결과를 배제한다. 새 기능도 오래된 응답이 새 페이지를 덮지 않도록 한다.
- changeChapter는 이동 전 persist, 기존 PDF 해제, 새 화를 fromStart=true로 연다.
- 마지막 쪽 자동 전환은 이미지 페이지 수, PDF 두쪽 범위, TXT 내부 textPage/textTotal 모두 고려한다.
- 이미지 페이지는 항상 `Math.min(container.clientHeight, container.clientWidth / total)` 높이로 화면 안에 맞춘다. 과거 저장된 `fit=width`는 로그인 시 `screen`으로 정규화하며, 읽기 설정에서는 한쪽/두쪽/자동 배치를 고른다. 하단 보기 버튼과 설정 패널 선택값을 동기화한다. 자동 배치는 `innerWidth > innerHeight`일 때 두쪽 보기이며, 세로가 더 길거나 정사각형이면 한쪽 보기다.
- 읽기 설정 패널은 바깥 pointerdown/pointerup/click을 document 캡처 단계에서 소비해 페이지 이동·스와이프·크롬 토글·도구 실행을 막고 클릭 시 닫는다. 패널 내부와 `#readerSettings`는 제외한다. 공통 `closeReaderSettings`가 패널 제거, AbortController 리스너 해제, `showReaderChrome(true)` 자동 숨김 타이머 재시작을 담당한다. 목차 선택·서재 복귀·뷰어 재생성에서도 정리한다.
- 화 순서는 동일 folder 배열 + 한국어 NFC normalize + numeric localeCompare. 별도 시리즈 DB/메타데이터 없음. 서로 다른 저장소의 같은 상대 폴더명이 섞일 가능성은 후속 검토 사항이다.

## 보안·파일 처리 범위

Argon2 비밀번호 해시, HttpOnly/SameSite=Strict 쿠키, 선택적 Secure. 기억하기 30일, 미선택 브라우저 세션 쿠키와 서버 24시간 만료. 변경 요청의 Origin이 있으면 Host와 비교. nosniff/frame deny/referrer 헤더 적용. 이것을 외부 서비스용 보안 감사 완료로 해석하지 않는다.

책 요청은 canonicalize 후 roots 안인지 확인. 스캔은 symlink 추적 안 함. 추가 저장소는 존재하는 절대 경로·읽기 가능 여부, 허용 경로, 중복/포함 관계를 확인하고 데이터 폴더를 거부한다. 로컬 경로 설정 등록은 Docker mount를 새로 생성하지 않는다. SMB 연결은 별도의 관리 경로 `KAME_DATA_DIR/smb/<SHA-256 연결 ID>`를 roots와 libraries에 등록한다. 저장된 경로의 재시작 시 재검증 및 심볼릭 링크/마운트 교체 조건은 강화 검토 대상이다.

ZIP/CBZ·DRM-free EPUB(EPUB 2/3)·PDF·TXT·이미지 폴더 지원. UTF-8/UTF-16 BOM/CP949 TXT. EPUB은 OPF spine 순서·Nav/NCX 목차·표지·XHTML 텍스트/인라인 삽화 분할을 기존 통합 `PageItem`(`image`/`text`) 스트림으로 변환하며, `META-INF/encryption.xml`의 콘텐츠 DRM은 거부(폰트 난독화 제외)한다. TXT+이미지는 파일명 순서의 별도 페이지로 처리. RAR/7z, 암호화/DRM 파일, 중첩 압축/PDF는 지원 범위 밖. 읽기 항목당 100MB, ZIP/EPUB 항목 수 제한 50,000. 대형 PDF 메모리 사용은 추가 검증 필요.

## 환경변수와 Docker 현재 상태

| 변수 | 의미 / 기본값 |
|---|---|
| KAME_SMBCLIENT_BIN | smbclient 실행 파일 / smbclient. 운영에서는 서버 관리자가 설정 |
| KAME_DATA_DIR | DB 경로 / data |
| KAME_WEB_DIR | 정적 파일 / web |
| KAME_LISTEN | bind / 0.0.0.0:8080 |
| KAME_LIBRARY_ROOTS | 기본 저장소; 세미콜론 구분 / /library/main |
| KAME_LIBRARY_MOUNTS | 설정 등록 허용 상위 경로; 지정하면 기본 허용 목록을 대체. 미지정은 /library + 환경변수 roots |
| KAME_SECURE_COOKIE | 문자열 true일 때 Secure 쿠키 |
| KAME_BOOKS_PATH | Compose용 호스트 책 경로, 필수 |
| KAME_PORT | Compose용 호스트 포트 / 8080 |

Docker 런타임에는 `smbclient`가 포함된다.

Dockerfile: rust:1.100-bookworm에서 release --locked 빌드 → debian:bookworm-slim, UID 10001, /data 명명 볼륨, /library/main 읽기 전용 책 마운트, 8080, curl /api/status healthcheck. Compose 프로젝트명 kame, 이미지 kame:local. 추가 마운트 예시는 주석에 있다.

현재 Docker 구성은 **미검증 변경 상태**. healthcheck/환경변수/단일 필수 책 마운트 개선 후 compose 재검증·이미지 빌드를 완료하지 않았다. Unraid 템플릿, 실제 appdata 경로, 권한·UID, 이미지 아키텍처, 이미지 전달·업데이트 절차는 배포 작업에서 확정해야 한다.

## SMB 연결 계약 (2026-11-18)

- 호스트는 ASCII 영숫자/점/대시/콜론만 허용하며 선행 대시는 거부한다. 포트는 1~65535, 기본 445. TCP probe는 DNS/연결 포함 3초 제한이며 이후 API도 각각 관리자 인증·입력 검증한다.
- `smbclient -A <authfile> -p <port> -g -L <host>`로 `Disk|name|comment`를 파싱한다. 계정이 둘 다 빈 경우 `-N` 게스트 허용. 비밀번호는 shell/argv로 전달하지 않는다. 임시 디렉터리 0700, 파일 0600; 정상/실패/타임아웃 종료에서 RAII로 삭제한다. 프로세스 강제 종료·전원 장애 시 잔여 임시 폴더가 있을 수 있다. DB 백업은 해당 파일을 포함하지 않는다.
- 연결은 UNC 대상과 `-D <subpath>`를 독립 argv로 전달하고, 새 임시 작업 디렉터리에서 고정 명령 `recurse ON; prompt OFF; mget *`를 실행한다. share의 구분자/따옴표/세미콜론/제어문자, subpath의 역슬래시/따옴표/세미콜론/제어문자·절대/상위 경로를 거부한다. 셸을 실행하지 않는다.
- 목록 제한 20초, 다운로드 제한 1800초. 타임아웃 시 자식 프로세스를 종료한다. stderr와 실패 stdout은 노출하지 않으며 다운로드 stdout도 폐기한다. 서버/도우미 출력에 자격 증명이 포함되어도 로그·오류 응답에 반영하지 않는다.
- 성공한 임시 사본을 관리 경로로 교체한 뒤 DB와 roots에 등록한다. 같은 host/port/share/subpath는 같은 ID로 갱신한다. 실패 다운로드는 기존 사본 유지. SMB connect/remove/scan은 async mutex로 직렬화한다. 파일 다운로드는 async 자식 프로세스로 실행한다.
- 비밀번호와 username을 저장하지 않으므로 `/scan`은 로컬 사본만 읽는다. 원격 갱신은 UI의 다시 내려받기로 인증을 다시 받아 `/smb/connect` 후 `/scan`. 연결됨 표시는 캐시 접근 가능 여부이며 원격 서버의 실시간 상태가 아니다.
- UI는 관리자에게만 표시. host/port 변경 시 단계 2·3, 자격 증명 변경 시 단계 3을 숨긴다. 이전 비동기 응답은 epoch로 배제한다. 공유 조회 성공 시 3단계의 필수 드롭다운에서 조회된 공유만 선택한다. 빈 목록이면 3단계를 숨기고 접근 가능한 공유가 없음을 안내한다. 공유 선택 시 표시 이름이 비었거나 이전 기본 공유 이름이면 선택한 이름으로 갱신하며 사용자 지정 이름은 보존한다. 재다운로드의 기존 공유는 새 조회 목록에 있을 때만 다시 선택한다. 성공 시 비밀번호 입력을 비운다.
- 실 SMB 서버/갱신 중 읽기 요청/전원 장애 복구·대용량 다운로드는 별도 현장 검증이 필요하다. CIFS 마운트나 privileged 컨테이너는 사용하지 않는다.

## 2026-11-18 전체 포맷 페이지 넘김 효과

읽기 설정의 **페이지 넘김 효과**는 `none`(바로 전환), `slide`(260ms 슬라이드), `curl`(340ms 3D 접힘·그라데이션 음영)이며 기본값은 `curl`이다. 잘못된 저장값은 로그인 시 `none`으로 정규화한다. 기존 사용자별 `/settings` 저장에 포함한다.

CBZ/ZIP·이미지 폴더·PDF·TXT 및 TXT 내부 쪽 이동에 공통 적용한다. `turn(delta)`에서 교체 전 실제 크기·스타일·텍스트 transform을 복제하고 PDF canvas 비트맵은 `drawImage`로 보존한다. 비동기 렌더 완료 후 LTR/RTL과 이동 방향에 맞춰 Web Animations로 전환한다. 오버레이는 포인터 이벤트를 받지 않으며 연속 입력·설정 재렌더·서재 복귀·책 열기·resize 시 취소한다. 초기 열기, resize, `none`, reduced-motion에서는 즉시 교체한다. 화 경계에서는 기존 다음 화 열기 동작을 유지한다.

검증: `node --check outputs/kame/web/app.js`, `node outputs/kame/tests/reader-navigation.cjs`, `python3 outputs/kame/tests/integration.py` 통과. HTTP 검사는 sandbox localhost 제한 후 권한을 허용한 재실행에서 통과. VM 검사는 세 모드의 이미지/PDF/TXT 탐색·화 경계, LTR/RTL 정/역방향, 오버레이 정리·가시성 복원·reduced-motion 및 PDF 비트맵 복사를 포함한다. 실제 애니메이션 시각 품질·기기 확인은 미실시. 요청에 따라 브라우저 자동화와 Docker 빌드·내보내기는 실행하지 않았다.


## 가운데 책등 및 드래그 추적 (2026-11-18)

- 두쪽 `curl`은 전체 폭 레이어를 회전하지 않는다. 진행 방향에 따라 오른쪽/왼쪽 반폭 leaf를 만들고 안쪽 가장자리(이미지 두 장의 실제 경계, TXT는 콘텐츠 폭의 50%)에서 ±115도로 접는다. 이전 spread의 반대쪽은 별도 정지 snapshot으로 유지하고 진행률 50% 이후 사라진다. 이미지·PDF·2열 TXT에 같은 경로를 사용하며 PDF bitmap도 보존한다.
- primary pointer의 수평 이동이 10px 초과이고 수직 이동보다 클 때 미리보기 전환을 시작한다. pointer capture와 `touch-action: pan-y`로 수평 드래그를 처리한다. 진행률은 `max(0, dx * sign) / max(180, width * (double ? .45 : .75))`를 0~1로 제한한다. Web Animation을 pause하고 linear 시간축을 scrub하므로 반대 방향으로 손을 되돌리면 진행률도 줄어든다.
- target을 렌더링하는 동안 최신 진행률·release 의도를 보관한다. pointerup에서 최종 진행률 .22 이상이면 남은 구간을 재생하고, 미달·pointercancel·capture 상실이면 역재생 후 원래 reader 위치를 복원하고 다시 렌더한다. 드래그 중 저장은 억제한다. 새 입력·설정·resize 등으로 취소해도 확정 전 위치를 복원한다. 화 경계 및 none/reduced-motion은 미리보기 없이 충분한 드래그의 release에서 기존 이동을 실행한다.
- 클릭·탭·방향키는 기존 260ms slide / 340ms curl 자동 전환을 유지한다. snapshotPage에는 하위 노드별 getComputedStyle 순회를 추가하지 않았다.
- VM 검증은 양 방향 spread leaf 위치·회전축·고정 반쪽, 이미지/PDF/TXT 드래그 확정·취소·되돌림, 렌더 지연 중 release와 pointer handler를 포함한다. 실제 브라우저 시각 품질·터치 기기는 미검증이다.

## 콘텐츠 경계 및 incoming underlay (2026-11-18)

- `contentBounds`는 canvas 직계 `.imagepage`/`.textviewport` 사각형의 tight union을 반환한다. snapshot은 이 경계에 고정하고 바깥 배경은 투명하게 유지한다. 이미지 두 장은 물리적 X 순서로 정렬하여 실제 페이지 사각형을 leaf 경계로 사용한다. TXT 두 열은 콘텐츠 중앙에서 나눈다. 노드별 computed-style 순회는 없다.
- curl 레이어는 incoming(z=4), outgoing stable(z=5), 정확한 turning-page 크기의 leaf(z=6) 순서다. incoming은 leaf 내부가 아닌 reader의 독립 자식이다. canvas를 숨기거나 전환 중 loading 문구로 교체하지 않는다.
- outgoing 애니메이션은 새 렌더/decode와 incoming snapshot 준비까지 0에서 대기한다. 준비되면 자동 전환을 재생하거나 보관한 drag 진행률을 적용하므로 비동기 로드 중 빈 밑면이 노출되지 않는다.
- 이미지 렌더 완료 시 앞뒤 spread를 `Image.decode()`로 백그라운드 준비한다. reader별 promise 캐시는 현재·인접 spread만 유지하며 실패 항목은 제거해 재시도한다. 이동 시 decode 완료 후 DOM을 교체한다. PDF/TXT는 기존 렌더 경로를 유지한다.
- 자동화 검사는 tight union·비대칭 이미지 leaf·레이어 순서·decode 재사용을 검증한다. 실제 브라우저 시각 품질·터치 기기는 별도 확인 대상이다.

## 가로 페이지 단독 표시 (2026-11-18)

- `isWideDimensions(w, h)`는 `w > h && h > 0`. 두쪽 모드에서도 현재 이미지/PDF가 가로면 단독 표시하며, 세로 다음에 가로가 오면 현재 세로도 단독 표시한다. 정사각형은 세로와 같은 배치다.
- 이미지는 현재 페이지부터 decode해 `imageCount`를 결정한다. PDF는 scale 1 viewport 비율을 `pdfWide` Map에 기록하고 `pdfCount`(1/2)로 렌더 폭·앞 이동·화 끝·진행도·범위 카운터를 계산한다. 표시 쪽수가 없는 최소 객체의 이동·진행도는 기존 두쪽 설정으로 fallback한다.
- PDF 뒤 이동은 두쪽 모드에서 직전 또는 두 쪽 전이 가로로 캐시되어 있으면 1쪽, 아니면 2쪽이다. 한쪽 모드는 항상 1쪽이다. 단독 페이지의 fitMedia는 전체 컨테이너를 사용하고 curl은 단일 leaf로 처리한다. 취소 시 원래 쪽수·위치를 복원하며 얕은 복사의 Map 참조는 유지한다.

## 오디오 제거 (2026-11-18)

파도 소리와 같은 이름 MP3 BGM은 제거했다. manifest는 `bgm` 필드를 반환하지 않고 `GET /books/{id}/bgm` 경로도 제공하지 않는다. 프런트엔드는 로그인 시 기존 설정의 `waveVolume`을 삭제하며 이후 설정 저장에 포함하지 않는다. 기존 DB를 직접 마이그레이션하지 않는다.

## Flutter 앱 (`outputs/kame_app/`)

- `lib/core/app_controller.dart`: 시작 모드·설정·진행도 상태. `LibraryRepository` 경계 아래 `LocalLibraryRepository`(SQLite, 로컬 스캔·ZIP·이미지·TXT)와 `ServerLibraryRepository`(`/api/*`, cookie_jar, 로그인 기억하기 시 secure storage 쿠키 보존)를 교체한다. PDF는 pdfrx로 렌더링한다.
- `lib/data/platform/local_folder_access.dart`: `LocalFolderAccess` 추상화. Android `MainActivity.kt`의 `dev.kame/storage` SAF 채널은 지속 URI 권한과 내부 복사·refresh를 담당한다. 파일 가져오기는 file_picker. cleanup은 심볼릭 링크 해석 후 app support의 `imports` 또는 형제 `files/libraries` 하위 복사본만 삭제한다. `removeLocalSource`는 책을 unavailable로 남기고 진행도를 보존한다.
- `lib/ui/screens/reader_screen.dart`: 화면 맞춤·한쪽/두쪽/자동·wide 단독·TXT 내부 쪽 seek·앱 리더 회전 잠금. 전환은 outgoing/incoming 크기의 최댓값 영역에서 각각 중앙 정렬하고, curl leaf 분할에는 outgoing 크기와 페이지 수를 사용한다. load/settle/실패 시 snapshot 크기를 초기화한다. none 및 접근성 애니메이션 비활성화는 전환 효과 없이 확정한다. 이 모드와 화 경계의 수평 드래그는 signed 이동량을 누적하고 release에서 절댓값 .22 이상일 때 한 번만 이동한다. slide/curl은 드래그 중 미리보기를 갱신하고 release에서 .22 이상이면 확정하며 cancel은 복원한다. 드래그 종료·취소 시 누적량과 입력 잠금을 초기화한다. 단일 seek 위치는 Slider 비활성화.
- `lib/data/platform/local_smb_access.dart`: 로컬 모드 SMB 추상화 `LocalSmbAccess` (`probe`, `listShares`, `connect`) 및 `DeviceLocalSmbAccess` 구현. `probe`는 Dart `Socket.connect`(3s)로 TCP 도달성만 확인하고, Android에서는 `MethodChannel('dev.kame/storage')`의 `'smbShares'` / `'smbConnect'`를 `android/.../LocalSmb.kt`(`smbj 0.14.0` + `dcerpc 0.12.13` + `BCSecurityProvider`)로 위임한다. `LocalFolderSource`의 `id`는 `'smb_' + sha256('$host:$port\n$share\n$subpath')`로 결정되며 `kind == 'smb'`로 저장된다. 계정·비밀번호는 메모리 폼에만 두고 SQLite·JSON 어디에도 저장하지 않는다. Android 내려받기는 `files/libraries/.staging_<id>`에 지원 확장자(`cbz`/`zip`/`pdf`/`txt`/이미지)만 복사(심볼릭/reparse/dot/숨김/경로 이탈 제외)한 뒤 기존 `<id>`와 원자적으로 교체해 실패 시 이전 사본을 보존한다. `연결 해제`는 `cleanup`으로 앱 내부 사본만 삭제하고 읽기 진행도는 보존한다. iOS에서는 현재 `UnsupportedError`를 반환하며 향후 네이티브 SMB 채널을 붙일 수 있도록 경계만 분리했다.
- iOS 폴더 접근은 security-scoped bookmarks로 확장해야 하며 현재 가져오기 경로만 제공한다. Info.plist·Xcode 서명/설정 및 실제 빌드 검증은 남아 있다.
- 앱 검증 및 APK 상태는 VALIDATION.md, 실행 명령은 [앱 README](../../kame_app/README.md) 참조. 서버 src/web 계약은 이번 작업에서 변경하지 않았다.

## 전역 기본값과 책 범위 읽기 설정 (2026-11-18)

`GET/PUT /api/settings`와 앱 SQLite `settings`는 동일한 JSON을 사용한다. 최상위 `theme`, `spread`, `direction`, `transition`, `font`, `line`, `fit: "screen"` 및 앱 `orientationLock`은 전역 기본값이다. `theme`은 메인과 리더 어디서 바꿔도 전역에만 저장한다. `folderSettings`는 변경한 읽기 키만 담는 맵이다. 책의 `folder` 배열이 있으면 키는 `f:` + JSON 배열(예: `f:["만화","작품"]`), 빈 배열이면 `b:` + 책 ID다. 같은 폴더의 화는 오버라이드를 공유하고 루트 단독 책은 개별 적용한다. 웹은 `/books` 목록의 `folder`를 리더에 보관한다. 앱은 `ReaderSettings.effectiveFor(book)`로 유효값을 계산한다. 잘못된 폴더 키/값은 로드 시 정제하며 테마·fit은 폴더 맵에서 제외한다. 리더의 되돌리기 버튼은 해당 scope 항목만 삭제한다. 서버 PUT은 JSON 객체와 최대 131072바이트를 허용한다.

## 폴더별 첫 페이지 표지 단독 설정 및 리더 짝 맞추기 (2026-11-19)

- **`coverSingle` (`bool`, 기본 `false`)**: 전역 및 `folderSettings` 오버라이드에 포함된다(`false` = `'두 쪽부터 시작'`, `true` = `'첫 페이지 1쪽만 (표지)'`). 비-boolean 값은 로드/정제 시 무시하고 기본값 `false`로 정규화한다. 서버 `src/main.rs` 변경 없이 기존 `/settings` JSON 저장 계약을 사용한다.
- **리더 `짝 맞추기` (`soloPages`)**: 책 진행도 `position.soloPages` (`int[]`, 오름차순 0-based 페이지 인덱스)에 저장되며 책 내부 화 이동(`fromStart = true`) 시 초기화된다. 단일 페이지 단독 여부는 `isSoloIndex(idx)`:
  - `idx == 0`: `coverSingle !== soloPages.has(0)` (XOR — `coverSingle`이 켜져 있어도 0쪽에서 짝 맞추기로 1–2쪽 묶기로 뒤집을 수 있음)
  - `idx > 0`: `soloPages.has(idx)` (가로 wide 페이지 다음의 짝 어긋남도 해당 인덱스에서 바로 보정)
- **`shiftSpread()` 동작**: 두 쪽 보기 non-TXT 화면에서만 버튼을 표시한다(`!isDouble()` 또는 TXT에서는 숨김). 현재 spread가 2쪽(`count === 2`)이면 현재 시작 인덱스 `idx`를 `soloPages`에서 토글해 단독으로 만들고 `idx + 1`로 이동해 `(idx+1, idx+2)`가 짝지어지도록 한다. 현재가 가로(wide)가 아닌 `isSoloIndex` 1쪽이면 토글을 해제해 `(idx, idx+1)`로 합친다. 물리적 가로(wide) 페이지 등 그 외 단독 페이지는 안내 토스트/스낵바(`'단독 페이지라 짝을 바꿀 수 없습니다'`)만 띄운다.
- **뒤로 이동 정합성**: 앞쪽 페이지들의 wide 여부가 모두 캐시(앱 `wide`, 웹 `imageWide`/`pdfWide`)되어 있으면 0쪽부터 `coverSingle`·`soloPages`·wide를 반영해 정합 spread를 재구성(`previousPage` / `previousSpreadIndex`)하므로 뒤로 넘길 때도 표지/보정 경계가 어긋나지 않는다.

## 웹·앱 전체 UI 리뉴얼 (2026-11-19)

- **테마 및 레이아웃**: `Ocean Sky`(라이트) / `Deep Ocean`(다크) 팔레트와 표면 계층(`surface2`, 상태 배지 `okBg/okText`·`warnBg/warnText`)을 유지한 채 웹([style.css](../web/style.css), [app.js](../web/app.js))과 앱([kame_theme.dart](../../kame_app/lib/ui/theme/kame_theme.dart), `ui/screens/*`) 전 화면을 정비했다.
- **반응형 탐색**: 800px 미만 모바일 폭에서는 웹(`.mobile-nav`, `@media (max-width: 800px)`)과 앱(`HomeShell` 내 `LayoutBuilder` 폭 분기) 모두 하단 고정 내비게이션 바로 전환하며, 웹 모바일 상단 헤더는 로그아웃 등 보조 버튼을 제공한다. 앱 `HomeShell.grid()`는 `tileWidth` 기준 `3:4.15` 표지 높이와 2줄 메타(`18 + 44 * scale`)를 반영해 `childAspectRatio`를 계산한다.
- **설정·SMB·리더 HUD**: 웹(`segMarkup`/`bindSegControl`)과 앱(`_SegPills`)의 읽기 설정 선택자를 세그먼트 필 컨트롤로 통일하고, SMB 3단계 연결 카드에 단계 진행 배지(`1 · 서버 확인` → `2 · 공유폴더 조회` → `3 · 저장소 등록`)를 추가했다. 리더는 상·하단 바만 반투명 플로팅 필 도크로 정리했으며, 웹 `#spread` 하단 토글 시 `#rspread` 세그먼트 필 상태도 동기화한다. 코어 페이지 넘김/두쪽 보기/드래그/`coverSingle`/`shiftSpread`/백엔드 계약은 변경하지 않았다.

## 리더 세로 스크롤 이동방식 (2026-11-19)

- **설정 계약**: `transition` 허용 값에 `'scroll'`을 추가해 `'none' | 'slide' | 'curl' | 'scroll'`로 확장하고 UI 라벨을 **화면 이동 방식**(`'세로 스크롤'`)으로 변경했다. 서버 `src/main.rs`의 `/settings` JSON 저장 계약(131072바이트 이하 객체)은 수정하지 않았다.
- **웹 (`outputs/kame/web/app.js`, `outputs/kame/web/style.css`)**:
  - `isScroll()`은 `activeSettings().transition === "scroll"`일 때 참이며, `isWideDimensions()`와 `isDouble()` 사이 순서에 위치한다(`tests/reader-navigation.cjs`의 VM 슬라이스 계약 보존).
  - 스크롤 모드에서는 항상 단일 세로 열로 렌더링하며(`renderScrollMode`), 다중 이미지는 0px 간격(`.scroll-image`, 웹툰 연속 스크롤)·`loading="lazy"`, PDF는 `IntersectionObserver` 기반 지연 캔버스 렌더링, 단일 TXT는 80자 문단 앵커·비율 기반 복원/저장(`scrollGoTo`/`syncScrollAnchor`)으로 처리한다.
  - 하단 끝에 `.scroll-end-nav`(`‹ 이전화`, `다음화 ›`, `서재로`)를 렌더링하고, `ArrowUp`/`ArrowDown`/`PageUp`/`PageDown` 스크롤 및 수평 드래그(`pointerdown`에서 `activeSettings().transition === "scroll"` 분기) 억제를 적용한다. 폭 변화 시에만 리사이즈 재렌더링한다.
- **앱 (`outputs/kame_app/lib/ui/screens/reader_screen.dart`)**:
  - 단일 TXT는 `SingleChildScrollView`와 3.5KB 문단 청크로, 이미지/PDF/혼합 책은 `CustomScrollView(center: _centerKey)`와 지속 종횡비 캐시(`_scrollRatios`) 기반 플레이스홀더로 구현해 초기 복원 위치에서 위/아래로 점프 없이 스크롤한다.
  - 스크롤 이벤트(`_onScrollNotification`)로 가시 item 인덱스·진행 비율(`offset`)·하단 도달 여부를 갱신하며, 화면에서 멀어진 `ui.Image`는 `addPostFrameCallback`에서 안전하게 `dispose()`해 메모리를 회수한다.
- **공통 HUD 동작**: 스크롤 모드에서는 하단 `한쪽/두쪽` 및 `짝 맞추기` 버튼을 숨기고 `'페이지로 보기'` 버튼을 표시해 직전 페이지 모드(`lastPagedTransition`, 기본 `'curl'`)로 즉시 전환할 수 있다. 화면 중앙 탭은 도구 바만 토글한다.

## 리더 네비바 표시 방식 (`alwaysShowChrome`) (2026-11-19)

- **설정 계약**: `alwaysShowChrome` (`bool`, 기본 `false`)을 추가해 전역 설정과 `folderSettings` 책/폴더별 오버라이드에서 모두 지원한다(`false` = `'터치 시 표시'`, `true` = `'상시 표시'`). 비-boolean 값은 로드/정제 시 무시하고 기본값 `false`로 정규화한다. 서버 `src/main.rs`의 `/settings` JSON 저장 계약(131072바이트 이하 객체)은 수정하지 않았다.
- **웹 (`outputs/kame/web/app.js`, `outputs/kame/web/style.css`)**:
  - `.reader.chrome-pinned` flex column 레이아웃(`header`/`footer` `position: static`, `.canvas` `flex: 1 1 0; min-height: 0;`)으로 상시 표시 시 이미지 `fitMedia()`·PDF 스케일·TXT 다단/스크롤 뷰포트가 상·하단 바 사이 높이에 맞춰져 콘텐츠를 가리지 않는다.
  - `showReaderChrome(show)`는 `activeSettings().alwaysShowChrome === true`일 때 `.chrome-pinned`/`.chrome-visible` 유지, `inert = false`, 3초 자동 숨김 타이머 억제를 적용한다. 리더 설정에서 옵션 변경 시 `showReaderChrome(true)`를 먼저 호출한 뒤 `renderPage()`로 크기를 재계산한다.
- **앱 (`outputs/kame_app/lib/ui/screens/reader_screen.dart`)**:
  - `alwaysShowChrome` 활성 시 `Column([_buildTopBar(pinned: true), Expanded(child: LayoutBuilder(builder: _buildViewportArea)), _buildBottomBar(pinned: true)])`로 배치해 뷰포트가 상·하단 바와 겹치지 않으며, 비활성 시 기존 `LayoutBuilder` + `Stack` 플로팅 오버레이와 3초 자동 숨김을 유지한다.
  - `showSettings()` 종료 시 `try/finally`로 `resetTimer()`를 보장해 설정 패널에서 `터치 시 표시`로 전환한 직후에도 자동 숨김 타이머가 누락되지 않는다.

## 완독 화면 폴더 단위 100% 완독 표시 (2026-11-20)

- **표시 계약**: `완독` 탭(`view === "finished"` / Flutter `view == 2`)은 폴더 안의 개별 완독 화를 나열하지 않고, **동일 `folder` 경로(`folder.length > 0`)의 모든 항목이 `finished === true`인 폴더만** 폴더 카드로 표시한다. 검색어가 있더라도 전체 책 목록(`allBooks`) 기준으로 먼저 100% 완독 여부를 판정한 뒤 검색 필터를 적용하므로, 일부 화만 읽은 시리즈가 검색어로 인해 완독 폴더로 오인 표시되지 않는다.
- **단독 루트 책**: 폴더에 속하지 않은 단독 책(`folder.length === 0`)은 기존과 같이 개별 항목으로 `b.finished === true`일 때 `완독`에 표시된다.
- **상호작용·탐색**:
  - 웹 `finishedEntries(allBooks, rawQuery)`([web/app.js](../web/app.js)) 및 앱 `computeFinishedView(books, rawQuery)`([navigation.dart](../../kame_app/lib/core/navigation.dart))는 폴더 내 한국어 자연 정렬 첫 번째 이용 가능 표지(`archive`/`folder` 우선)를 대표 표지로 선택하고 `완독 · N` 배지, `<상위 폴더> · N개 파일 · 100% 완독` 부제, 100% 진행 바를 표시한다.
  - 폴더 카드를 누르면 검색어를 비우고 `전체 서재`의 해당 폴더 경로로 진입해 화 목록 열람·재독·기록 초기화를 수행한다. 백엔드 `src/main.rs` API 계약은 변경하지 않았다.

## 스캔 시 사라진 파일 자동 삭제 (2026-11-20)

- **서버 `scan_sync`([src/main.rs](../src/main.rs))**: 접근 가능한 라이브러리 루트(`root.is_dir()`)를 모두 스캔한 뒤, 해당 루트 하위에 있던 책 중 이번 `records`에 없고 스캔 중 읽기 오류(`failed_paths`)도 발생하지 않은 항목은 `progress`와 `books`에서 삭제한다. 같은 SHA-256 해시의 이동·이름 변경은 `records`에 포함되므로 기존 진행도를 유지한 채 경로만 갱신하며, 연결되지 않은 오프라인 루트(`!root.is_dir()`)와 `DELETE /smb/{id}`로 해제한 SMB 연결의 책·진행도는 삭제하지 않는다.
- **앱 `LocalLibraryRepository.scan()`([local_library_repository.dart](../../kame_app/lib/data/repository/local_library_repository.dart))**: 접근 가능한 모든 로컬 소스(`Directory(source.path).exists()`)를 스캔한 뒤 `allFoundIds`에 없는 책을 `progress`·`covers`·`books`에서 삭제한다. 접근 불가능한 오프라인 소스·파일 읽기 오류(`failedPaths`)·`removeSource()`로 해제한 소스의 책과 진행도는 보존한다.

## 폴더블 접힘·펼침 별도 설정 프로필 (2026-11-24)

- **Android 네이티브 감지([FoldablePostureMonitor.kt](../../kame_app/android/app/src/main/kotlin/dev/kame/kame_app/FoldablePostureMonitor.kt), [MainActivity.kt](../../kame_app/android/app/src/main/kotlin/dev/kame/kame_app/MainActivity.kt))**:
  - Jetpack WindowManager(`androidx.window:window:1.3.0`)의 `WindowInfoTracker.getOrCreate(activity).windowLayoutInfo(activity)`와 `WindowMetricsCalculator.computeCurrentWindowMetrics(activity)`를 이벤트 기반으로 결합 수집한다(매 프레임 폴링 없음).
  - `lifecycleOwner.lifecycleScope.launch { repeatOnLifecycle(Lifecycle.State.STARTED) { ... } }` 내부에서만 수집하고 `onCancel`/`onDestroy`에서 `detach()`로 코루틴·`EventSink`를 해제해 백그라운드 CPU 소모 및 액티비티 컨텍스트 누수(`WindowLeaked`/`NPE`)를 차단한다.
  - `MethodChannel('dev.kame/foldable')`(`getPostureState`) 및 `EventChannel('dev.kame/foldable_events')`로 Dart에 전달하며, `onConfigurationChanged`·`onMultiWindowModeChanged`에서도 즉시 재계산한다.
  - **하이브리드 판별 규칙**: 현재 앱 창의 실제 가로 폭(`windowWidthDp`)이 Compact(`< 600dp`)이면 물리적 `FoldingFeature`가 존재하더라도 항상 `folded` 프로필로 강등(`narrowMultiWindowOverride = true`)해 분할 화면/팝업 창에서 2단·두쪽 레이아웃 깨짐을 방지한다. `widthDp >= 600dp`이면 `FoldingFeature`(`FLAT`/`HALF_OPENED`) 존재 또는 `heightDp >= 500dp`일 때 `unfolded`로 판정한다(일반 바형 폰의 가로 모드 `~800x360dp`는 `folded` 유지).
  - 빠른 반복 개폐 깜빡임 방지를 위해 Android(`180ms`)와 Dart(`160ms`)에서 구조적 동시성/타이머 디바운스와 동일 상태 복귀 시 즉시 취소를 적용한다.
- **메모리 캐싱·비동기 저장·라이브 적용([foldable_posture.dart](../../kame_app/lib/data/platform/foldable_posture.dart), [app_controller.dart](../../kame_app/lib/core/app_controller.dart), [settings_screen.dart](../../kame_app/lib/ui/screens/settings_screen.dart), [reader_screen.dart](../../kame_app/lib/ui/screens/reader_screen.dart))**:
  - `AppController`가 앱 시작 시 SQLite `kv('foldable_profiles_v1')`에서 `{enabled, folded, unfolded}`를 최초 1회 로드해 메모리에 캐싱한다. 접힘↔펼침 전환 시에는 메모리 프로필만 즉시 교체하며 디스크 I/O는 0회다.
  - 설정 변경 시에만 단일 비행(single-flight) 병합 방식으로 SQLite에 비동기 저장하고, 현재 활성 자세의 변경은 기존 `repository.saveSettings(settings)` 계약에도 동기화한다.
  - `SettingsScreen`의 `폴더블 화면별 설정`에서 현재 자세/분할 화면 보호 배지, `접힘 / 펼침 설정 따로 저장` 토글, 접힘/펼침 탭별 독립 편집 및 반대 상태 복사를 제공한다.
  - `ReaderScreen`은 `AppController` 리스너로 열람 중 접힘/펼침/분할 화면 전환 시 페이지 구성(`spread`)·`transition`(페이지↔스크롤)·`alwaysShowChrome`·회전 잠금·글자 크기 등을 실시간 반영하며, 열린 `읽기 설정` 바텀시트도 `ListenableBuilder`로 안전하게 동기화한다.
- **화면 회전 옵션 및 폴더블 개폐 방향 동기화([MainActivity.kt](../../kame_app/android/app/src/main/kotlin/dev/kame/kame_app/MainActivity.kt), [settings_screen.dart](../../kame_app/lib/ui/screens/settings_screen.dart))**:
  - `ReadingSettings`의 `화면 회전`(`orientationLock`)에서 `자동 회전`(`auto`), `세로 고정`(`portrait`), `가로 고정`(`landscape`), `현재 방향 고정`(`locked`) 4가지 옵션을 제공해 접힘/펼침 프로필별로 독립 지정할 수 있다.
  - Android `MainActivity.kt`는 `가로 고정`을 `SCREEN_ORIENTATION_SENSOR_LANDSCAPE`(좌/우 가로 양방향 허용, 세로·180° 차단)로, `세로 고정`을 `SCREEN_ORIENTATION_PORTRAIT`로 적용한다.
  - `isLandscapeNatural()`은 레터박싱된 액티비티 `resources.configuration.orientation` 대신 물리 디스플레이 크기(`windowManager.maximumWindowMetrics.bounds` / `getRealSize`)와 `display.rotation`으로 자연 방향을 계산해, 펼침 가로 상태에서 접힘 커버 화면으로 전환 시 `0°` 정방향이 가로(`270°`)로 오인되어 가로 고정되는 버그를 차단한다.
  - `onConfigurationChanged`에서 `smallestScreenWidthDp >= 550 → < 550` 접힘 전환 및 `AppController._commitPostureState` 자세 전환 시 `auto` 모드 방향을 즉시 재동기화(`resyncAutoOrientationForDisplay`)한다.


