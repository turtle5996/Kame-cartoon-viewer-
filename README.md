# Kame

> 개인 NAS·홈서버와 모바일 기기를 위한 셀프호스팅 만화·EPUB·PDF·TXT 서재 및 리더  
> **Rust(Axum) + SQLite + 순수 웹 뷰어** · **Flutter Android 앱 (로컬 오프라인 / 서버 동기화)**

[![License: MIT](https://img.shields.io/badge/License-MIT-2563EB.svg)](LICENSE)
[![Server: Rust](https://img.shields.io/badge/Server-Rust%20%2F%20Axum-0F172A.svg)](#3-아키텍처-및-기술-스택)
[![App: Flutter](https://img.shields.io/badge/App-Flutter%20Android-0284C7.svg)](#8-apk-배포판을-쉽게-내려받게-하는-방법-github-배포-가이드)

> **Android 최신 APK 바로 받기**: [`kame-android-latest.apk` 다운로드](https://github.com/turtle5996/Kame-cartoon-viewer-/releases/latest/download/kame-android-latest.apk) · [전체 릴리즈 목록](https://github.com/turtle5996/Kame-cartoon-viewer-/releases)

---

## 목차

1. [프로젝트 개요](#1-프로젝트-개요)
2. [주요 기능](#2-주요-기능)
3. [아키텍처 및 기술 스택](#3-아키텍처-및-기술-스택)
4. [서버 설치 및 실행 (Docker, 소스)](#4-서버-설치-및-실행-docker-소스)
5. [초기 설정 및 사용법](#5-초기-설정-및-사용법)
6. [Android 앱 사용법](#6-android-앱-사용법)
7. [기술 명세 요약 (API, DB, 설정 계약)](#7-기술-명세-요약-api-db-설정-계약)
8. [APK 배포판을 쉽게 내려받게 하는 방법 (GitHub 배포 가이드)](#8-apk-배포판을-쉽게-내려받게-하는-방법-github-배포-가이드)
9. [개발·테스트·백업 및 복원](#9-개발테스트백업-및-복원)
10. [라이선스 및 서드파티 고지](#10-라이선스-및-서드파티-고지)

---

## 1. 프로젝트 개요

**Kame**는 개인 NAS나 홈서버에 보관된 만화·웹툰·PDF·텍스트 소설을 폴더 구조 그대로 탐색하고, PC·태블릿·스마트폰 어디서나 쾌적하게 이어 읽을 수 있도록 만든 독립 구현 오픈소스 프로젝트입니다.

- **가벼운 서버**: 단일 Rust 바이너리 + 내장 SQLite + 빌드 도구 없는 순수 HTML/CSS/JS 웹 UI로 구성되어 저전력 NAS/미니PC에서도 적은 리소스로 동작합니다.
- **오프라인·온라인 겸용 Android 앱**: Kame 웹서버에 연결해 읽기 진행도와 설정을 동기화할 수도 있고, 서버 없이 폰 내부 폴더(SAF)나 NAS SMB2/3 공유 폴더를 직접 연결해 오프라인 리더로 사용할 수도 있습니다.
- **원본 파일 비파괴**: 연결된 책 저장소는 읽기 전용으로 다루며, 파일 이름 변경이나 폴더 이동이 발생해도 콘텐츠 해시(SHA-256) 기반으로 읽기 진행도를 유지합니다.

---

## 2. 주요 기능

### 지원 포맷 및 제한
| 구분 | 지원 범위 |
|---|---|
| 압축 파일 | `CBZ`, `ZIP` (내부 이미지·TXT 자연 정렬, 스트리밍 중앙 디렉터리/표지 추출) |
| 이미지 폴더 | `JPG`, `JPEG`, `PNG`, `WebP`, `GIF`, `BMP` |
| 문서 / 소설 | `EPUB` (DRM-free EPUB 2/3 — OPF spine·Nav/NCX 목차·표지·본문/삽화 통합 뷰어), `PDF` (웹: 내장 PDF.js, 앱: `pdfrx`/PDFium), `TXT` (`UTF-8`, `UTF-16 LE/BE BOM`, `EUC-KR`, `CP949` 자동 판별) |
| 혼합 폴더·압축 | 폴더/ZIP 내 이미지와 TXT가 섞여 있으면 파일명 자연 정렬 순서대로 이어서 표시 |
| 미지원 / 안전 한도 | 암호화된 ZIP·PDF, DRM 보호 `EPUB`, `RAR`/`7z`, 중첩 압축·PDF 미지원 / 읽기 항목당 최대 `100MB`, ZIP/EPUB 항목 최대 `50,000`개 |

### 서재 탐색 및 고속 증분 스캔
- **실제 폴더 계층 탐색**: 별도 메타데이터 DB 없이 NAS 폴더 구조를 그대로 반영하며, 한국어 NFC 정규화 기반 자연 숫자 정렬(`1화, 2화, 10화`)을 적용합니다.
- **작품·화 목록 UI**: 작품 폴더 내부는 썸네일이 있는 세로 목록과 상단 **보던 화 바로 읽기** 버튼을 제공합니다.
- **전체 검색 / 읽는 중 / 완독 탭**:
  - 검색 시 하위 폴더 내부까지 통합 검색합니다.
  - **완독** 탭은 폴더 내 모든 화가 100% 완독된 시리즈만 폴더 카드로 묶어 표시하며, 클릭 시 해당 작품의 화 목록으로 바로 이동합니다(루트 단독 책은 개별 표시).
- **고속 증분 스캔 (`scan_cache`)**:
  - 크기·수정시각(`mtime`) 및 폴더 메타 지문이 바뀌지 않은 항목은 재해싱을 생략합니다.
  - 신규·변경 파일만 서버에서는 멀티스레드 병렬 SHA-256 해싱, 앱에서는 스트리밍 ZIP 파싱으로 처리합니다.
  - 접근 가능한 저장소에서 삭제된 파일은 다음 스캔 시 서재·진행도에서 자동 정리되며, 일시적으로 오프라인인 저장소나 연결 해제한 SMB 항목의 기록은 보존합니다.

### 리더(뷰어) 경험
- **페이지 구성**: `한쪽 보기`, `두쪽 보기`, `화면에 맞게 자동(가로 > 세로)` 지원.
- **가로(양면) 페이지 자동 단독 표시**: 두쪽 보기 중에도 가로가 세로보다 긴 이미지는 자동으로 한 화면 단독 표시하며, 앞선 세로 페이지도 짝이 어긋나지 않게 분리합니다.
- **첫 페이지 보기(표지) & 짝 맞추기**:
  - 전역 또는 작품 폴더별로 **첫 페이지 1쪽만(표지)** 옵션을 지정할 수 있습니다.
  - 두쪽 보기 중 짝이 어긋난 구간에서는 하단 **짝 맞추기** 버튼으로 1쪽씩 밀어 맞출 수 있으며(책별 `soloPages` 저장), 뒤로 넘길 때도 경계가 유지됩니다.
- **읽는 방향**: `왼쪽 → 오른쪽 (LTR)` / `오른쪽 → 왼쪽 (RTL)` 지원. 탭 영역·스와이프·슬라이드·책장 넘김 방향이 읽는 방향과 일치합니다.
- **화면 이동 방식 (4종)**:
  - `없음 (바로 전환)`
  - `슬라이드` (LTR/RTL 방향 일치)
  - `책장 넘김 (3D 접힘)` — 앱에서는 `RepaintBoundary` 캐싱, 다운샘플 디코딩, 인접 페이지 프리페치, 빠른 연속 탭 인터럽트 적용으로 저사양 기기 최적화
  - `세로 스크롤` — 웹툰·이미지 간격 `0px` 연속 스크롤, 끝부분 다음 화 이동 카드, 원클릭 페이지 보기 복귀
- **드래그 넘김 & 자동 다음 화 이동**: 좌우 드래그로 실시간 넘김 미리보기/취소가 가능하며, 마지막 페이지에서 다음 방향으로 넘기면 같은 폴더의 다음 화 첫 페이지로 자동 이동합니다.
- **네비바 표시 & 테마**: `터치 시 표시(3초 자동 숨김 오버레이)` / `상시 표시(본문 가림 없는 고정 바)` 선택 가능, `라이트 · 푸른 하늘 (Ocean Sky)` / `다크 · 깊은 바다 (Deep Ocean)` 테마 제공.
- **폴더·책별 설정 오버라이드**: 메인 설정은 전역 기본값이며, 리더 내부에서 변경한 설정(테마 제외)은 해당 작품 폴더 전체(또는 루트 단독 책)에만 별도 저장됩니다.

### Android 앱 전용 기능
- **로컬 오프라인 모드**: Android SAF 폴더 지속 권한 연결, 파일/압축 가져오기, 내장 네이티브 **SMB2/3 클라이언트(`smbj`)**로 NAS 공유 폴더를 앱 내부로 내려받아 오프라인 열람(원본 비변경, SMB 자격증명 미저장).
- **서버 연동 모드**: Kame 서버의 `/api/*`와 연동하며 로그인 유지 시 세션 쿠키를 기기 보안 저장소(`flutter_secure_storage`)에 보관합니다.
- **네이티브 자동 회전 토글 & 180° 거꾸로 차단**:
  - 설정의 **자동 회전** ON/OFF 토글 스위치로 제어합니다.
  - Android 네이티브(`MainActivity.kt`)가 단일 방향 상수로 직접 제어하므로, **자동 회전 OFF** 시 스마트폰 시스템 자동회전이 켜져 있어도 화면 고정이 풀리지 않습니다.
  - **자동 회전 ON** 시에도 0°/90°/270°만 전환하고 **180° 거꾸로 뒤집힘(`portraitDown`)은 항상 차단**합니다.

### 멀티유저 · 보안 · 데이터 보존
- **폐쇄형 개인 서버 모델**: 최초 1회 관리자 계정만 생성 가능하며 공개 회원가입이 없습니다. 관리자가 가족/지인 계정을 생성·비활성화·비밀번호 초기화할 수 있습니다.
- **인증 보안**: `Argon2` 비밀번호 해시, `HttpOnly` + `SameSite=Strict` (+ 선택적 `Secure`) 세션 쿠키, 로그인 실패 횟수 제한, 비밀번호 변경/전체 로그아웃 시 기존 세션 즉시 무효화.
- **사용자별 격리**: 계정마다 읽기 진행도·완독 여부·리더 설정을 독립 저장합니다.
- **자동 백업**: 서버 기동 전 기존 DB가 있으면 SQLite Online Backup API로 `/data/backups`에 일관된 백업을 생성합니다.

---

## 3. 아키텍처 및 기술 스택

```text
┌─────────────────────────────┐        ┌──────────────────────────────┐
│   Web Browser (PC / Mobile) │        │   Kame Flutter App (Android) │
│   HTML / CSS / Vanilla JS   │        │  - Server Mode (/api/*)      │
│   Bundled PDF.js 4.10.38    │        │  - Local Mode (SQLite + SAF  │
└──────────────┬──────────────┘        │    + Native SMB2/3 + pdfrx)  │
               │                       └──────────────┬───────────────┘
               └──────────────┬───────────────────────┘
                              │ Same-origin / HTTPS Cookie API (/api/*)
                              ▼
               ┌──────────────────────────────────────┐
               │      Kame Server (Rust / Axum)       │
               │  - Auth (Argon2 + Cookie Sessions)   │
               │  - Incremental Scanner (scan_cache)  │
               │  - Streaming Reader (CBZ/EPUB/PDF/TXT/IMG)│
               │  - Optional SMB Fetch (smbclient)    │
               └──────────┬──────────────────┬────────┘
                          │                  │
                          ▼                  ▼
               ┌──────────────────┐  ┌────────────────────────┐
               │ SQLite (WAL)     │  │ Book Storage (ReadOnly)│
               │ /data/kame.sqlite│  │ /library/main, ...     │
               └──────────────────┘  └────────────────────────┘
```

| 영역 | 주요 기술 |
|---|---|
| 서버 (`kame/`) | Rust (Edition 2021, `1.100+`), Axum `0.8`, Tokio `1`, `rusqlite` `0.32` (bundled SQLite + backup), `argon2`, `zip` `2`, `sha2`, `encoding_rs`, `walkdir`, `natord` |
| 웹 프론트엔드 (`kame/web/`) | 빌드 도구 없는 순수 HTML5 / CSS3 / Vanilla ES JS, 로컬 내장 `PDF.js 4.10.38` (외부 CDN 호출 없음) |
| 모바일 앱 (`kame_app/`) | Flutter / Dart (`sdk ^3.12.2`), `sqflite`, `pdfrx`, `flutter_secure_storage`, `archive`, `file_picker`, Android Kotlin (`smbj 0.14.0`, `dcerpc 0.12.13`, `OrientationEventListener`) |
| 컨테이너 | 멀티스테이지 Docker (`rust:1.100-bookworm` → `debian:bookworm-slim`), 비루트 실행(`UID 10001`, `GID 100` `users` 그룹 호환), `smbclient` 내장 |

---

## 4. 서버 설치 및 실행 (Docker, 소스)

### 방법 A: Docker Compose (권장)

```sh
cd kame
cp .env.example .env
```

`.env` 파일에서 실제 책 폴더 경로와 포트를 지정합니다.

```env
KAME_BOOKS_PATH=/path/to/your/books
KAME_PORT=8080
# HTTPS 리버스 프록시 뒤에서 운영할 때만 true
KAME_SECURE_COOKIE=false
```

컨테이너를 빌드하고 백그라운드로 시작합니다.

```sh
docker compose up -d --build
```

> **업데이트 시 주의**: 데이터를 보존하려면 `docker compose up -d --build`를 사용하세요. `docker compose down -v`는 DB 볼륨(`kame-data`)을 삭제하므로 사용하지 마세요.

### 방법 B: `docker run` (또는 Unraid / 사전 빌드 이미지)

미리 내보낸 이미지 파일(`kame-amd64.tar.gz`)이 있다면 먼저 로드합니다.

```sh
docker load -i kame-amd64.tar.gz
```

컨테이너 실행 예시:

```sh
docker run -d \
  --name kame \
  --restart unless-stopped \
  -p 8080:8080 \
  -v kame-data:/data \
  -v /path/to/books:/library/main:ro \
  kame:local
```

- 호스트 폴더(`/path/to/kame-data`)를 `/data`에 직접 바인드 마운트할 때는 컨테이너 계정(`UID 10001`)에 쓰기 권한을 부여하세요.
  ```sh
  mkdir -p /path/to/kame-data && chown -R 10001:100 /path/to/kame-data
  ```
- 책 저장소는 읽기 전용(`:ro`) 마운트를 권장하며, `UID 10001` 또는 `users`(GID `100`) 그룹에 읽기·디렉터리 탐색 권한이 있어야 합니다.

### 방법 C: Rust 소스에서 직접 실행

Rust `1.100+` 및 C 컴파일러가 필요합니다.

```sh
cd kame
KAME_DATA_DIR=./data \
KAME_LIBRARY_ROOTS='/path/to/books;/path/to/more-books' \
cargo run --release
```

### 서버 환경변수 목록

| 변수명 | 기본값 | 설명 |
|---|---|---|
| `KAME_LISTEN` | `0.0.0.0:8080` | 서버 바인딩 주소 (`127.0.0.1:8080`으로 로컬 전용 제한 가능) |
| `KAME_DATA_DIR` | `data` (Docker: `/data`) | SQLite DB, 자동 백업(`/backups`), SMB 로컬 캐시(`/smb`) 경로 |
| `KAME_WEB_DIR` | `web` (Docker: `/app/web`) | 정적 웹 UI 파일 디렉터리 |
| `KAME_LIBRARY_ROOTS` | `/library/main` | 초기 기본 저장소 경로 (복수 경로는 `;`로 구분) |
| `KAME_LIBRARY_MOUNTS` | `/library` + 기본 roots | 관리자 설정 UI에서 추가 등록을 허용할 상위 경로 목록 (`;` 구분) |
| `KAME_SECURE_COOKIE` | `false` | HTTPS 리버스 프록시 환경에서 `true` 설정 시 쿠키에 `Secure` 속성 부여 |
| `KAME_SMBCLIENT_BIN` | `smbclient` | 서버 SMB 연동용 `smbclient` 바이너리 경로 |

---

## 5. 초기 설정 및 사용법

1. **최초 관리자 생성**: 브라우저에서 `http://<서버IP>:<포트>`로 접속해 최초 관리자 아이디와 비밀번호(10자 이상)를 생성합니다. 최초 설정은 한 번만 열립니다.
2. **서재 스캔**: 로그인 후 **설정 → 내 저장소 → 서재 스캔**을 누르면 마운트된 책들이 서재에 등록됩니다.
3. **추가 로컬 저장소 등록**: Docker 볼륨에 `/path/to/extra:/library/extra:ro`를 연결한 뒤, 관리자 **설정 → 내 저장소**에서 `/library/extra`를 등록하고 스캔합니다.
4. **SMB 저장소 연결 (다른 NAS에서 가져오기)**:
   - 관리자 **설정 → SMB 저장소 연결**에서 `1. 서버 주소/포트 확인` → `2. 로그인 및 공유폴더 조회(게스트는 빈칸)` → `3. 공유폴더 선택·내려받기` 순서로 진행합니다.
   - 비밀번호는 임시 인증 파일(`0600`)로만 사용하고 작업 종료 즉시 삭제하며 DB/로그에 저장하지 않습니다.
   - 내려받은 사본은 `/data/smb/<연결ID>`에 보관되며, NAS에 새 책이 추가되면 **다시 내려받기 → 서재 스캔**으로 갱신합니다.
5. **리더 단축 조작 (웹)**:
   - 책 좌우 35% 클릭/탭, 좌우 드래그, 방향키(`←`/`→`): 페이지 넘김
   - 중앙 30% 또는 바깥 여백 클릭, `Tab`/`Space`: 상·하단 네비바 토글

---

## 6. Android 앱 사용법

앱을 처음 실행하면 두 가지 시작 모드 중 하나를 선택할 수 있으며, 설정에서 언제든 전환할 수 있습니다.

1. **로컬 서재 (오프라인)**
   - **+ 폰 폴더 연결**: Android SAF로 기기 내 폴더를 연결합니다.
   - **파일 / 압축 가져오기**: 개별 CBZ/ZIP/EPUB/PDF/TXT 파일을 앱으로 복사합니다.
   - **SMB 저장소 연결**: 로컬 Wi-Fi의 NAS 공유 폴더(SMB2/3)에서 앱 내부로 책을 내려받아 오프라인으로 읽습니다.
   - **진행도 백업 / 복원**: 로컬 읽기 기록을 `kame-progress.json`으로 내보내거나 복원할 수 있습니다.
2. **Kame 웹서버 연결**
   - 실행 중인 Kame 서버 주소(`http://...` 또는 `https://...`)와 계정으로 로그인합니다.
   - 웹 브라우저와 동일한 읽기 진행도·완독 상태·폴더별 리더 설정을 실시간 동기화합니다.

---

## 7. 기술 명세 요약 (API, DB, 설정 계약)

### 저장소 디렉터리 구조
```text
kame/                      # Rust 서버 + 웹 UI
├── src/main.rs            # Axum API, 인증, 증분 스캐너, 스트리밍 리더, SMB 연동
├── web/                   # 순수 JS/CSS/HTML 웹 뷰어 및 내장 PDF.js
├── scripts/restore.py     # DB 무결성 검사 및 복원 스크립트
├── tests/                 # HTTP 통합 테스트(integration.py), JS 탐색 테스트(reader-navigation.cjs)
├── Dockerfile             # 멀티스테이지 Linux 컨테이너 이미지
├── compose.yaml           # Docker Compose 설정
└── .env.example           # 환경변수 템플릿

kame_app/                  # Flutter 모바일 앱
├── lib/core/              # 상태 관리(AppController), 모델, 자연 정렬·탐색, 텍스트 디코더
├── lib/data/repository/   # LocalLibraryRepository(SQLite), ServerLibraryRepository(/api/*)
├── lib/data/platform/     # SAF, SMB2/3, 네이티브 화면 회전 채널 추상화
├── lib/ui/                # Ocean Sky/Deep Ocean 테마, 홈·리더·설정 화면
├── android/               # MainActivity.kt (SAF + Orientation), LocalSmb.kt (smbj)
└── test/widget_test.dart  # 단위·위젯·애니메이션·회전·스캔 자동화 테스트
```

### 주요 REST API (`/api` 접두사)
| 경로 | 권한 | 역할 |
|---|---|---|
| `GET /api/status`, `POST /api/setup` | 공개 / 최초 1회 | 초기 관리자 설정 여부 확인 및 생성 |
| `POST /api/login`, `POST /api/logout`, `GET /api/me` | 공개 / 로그인 | 세션 쿠키 로그인·로그아웃·내 정보 |
| `PUT /api/password`, `DELETE /api/sessions` | 로그인 | 본인 비밀번호 변경, 모든 기기 로그아웃 |
| `GET/POST /api/users`, `PUT /api/users/{id}` | 관리자 | 사용자 계정 생성·활성화/중지·비밀번호 재설정 |
| `GET/POST /api/libraries`, `POST /api/scan` | 관리자 | 저장소 등록 및 증분 서재 스캔 |
| `POST /api/smb/{probe,shares,connect}`, `DELETE /api/smb/{id}` | 관리자 | SMB 서버 확인·공유 조회·내려받기·연결 해제 |
| `GET /api/books`, `GET /api/books/{id}`, `GET /api/books/{id}/pages/{index}` | 로그인 | 서재 목록, 책 매니페스트, 페이지 바이너리 전송 |
| `PUT/DELETE /api/books/{id}/progress`, `POST /api/progress/reset` | 로그인 | 진행도 저장·초기화(단건/일괄) |
| `PUT /api/books/{id}/cover` | 관리자 | 특정 이미지 페이지를 책 표지로 지정 |
| `GET/PUT /api/settings` | 로그인 | 전역 + `folderSettings` JSON 설정 조회·저장 |
| `GET /api/backup` | 관리자 | 일관된 SQLite 백업 파일 다운로드 |

### SQLite 스키마 (`user_version = 1`, WAL 모드)
- `users`, `sessions`, `attempts`: 계정(Argon2 해시), 만료 세션 토큰, 로그인 실패 제한
- `books`, `progress`: 콘텐츠 SHA-256 책 ID, 사용자별 진행도 JSON(`item`, `offset`, `pdfPage`, `soloPages`), `fraction`, `finished`, `updated`
- `settings`: 사용자별 전역 및 `folderSettings` (`f:[...]` 폴더 단위 / `b:<id>` 루트 단독 책 단위) JSON
- `libraries`, `smb_libraries`: 등록 저장소 및 SMB 연결 메타데이터(자격증명 제외)
- `scan_cache`: 증분 스캔용 `path`, `kind`, `size`, `mtime`, `id` 메타 캐시

---

## 8. APK 배포판을 쉽게 내려받게 하는 방법 (GitHub 배포 가이드)

일반 사용자가 저장소에서 APK를 찾고 설치·업데이트하기 쉽게 하려면 아래 4가지를 조합하는 것이 가장 효과적입니다.

### ① 정식 릴리즈 서명 키스토어 고정 (필수 선행 작업)
디버그 키로 빌드한 APK는 빌드 머신이 바뀌면 **기존 앱 위에 덮어쓰기 업데이트가 불가능**합니다. 최초 공개 전 정식 키스토어를 한 번 생성해 안전하게 백업하세요(절대 Git에 커밋 금지).

```sh
keytool -genkey -v \
  -keystore kame-release.jks \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias kame
```

- 로컬 빌드 시: `kame_app/android/key.properties.example`을 복사해 `android/key.properties` 작성 (`.gitignore` 제외 확인).
- GitHub Actions 자동 빌드 시: 키스토어 파일을 Base64로 인코딩해 GitHub Repository Secrets(`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, `ANDROID_KEY_ALIAS`)에 등록합니다.

### ② GitHub Releases + 고정 최신 다운로드 URL 제공
GitHub Releases는 `/releases/latest/download/<고정파일명>` 경로를 공식 지원합니다. 매 릴리즈마다 고정 파일명(`kame-android-latest.apk`)을 함께 첨부하면, README 상단 다운로드 버튼 링크를 버전이 올라갈 때마다 바꿀 필요가 없습니다.

- **권장 첨부 파일 구성**:
  - `kame-android-latest.apk` (최신 universal APK — README 고정 링크용)
  - `kame-v1.0.0-arm64-v8a.apk` (`--split-per-abi`로 용량을 ~75MB → ~30MB 수준으로 경량화, 최신 대부분의 안드로이드 폰용)
  - `kame-v1.0.0-universal.apk` (기기 아키텍처를 모르는 사용자용)
  - `SHA256SUMS.txt` (무결성 검증용 체크섬)

### ③ GitHub Actions로 태그 푸시 시 APK 자동 빌드·릴리즈
저장소에 `.github/workflows/release-android.yml`을 추가하면 `git tag v1.0.1 && git push origin v1.0.1`만으로 서명된 APK들이 자동으로 Release 페이지에 올라갑니다.

```yaml
name: Release Android APK

on:
  push:
    tags:
      - "v*"

permissions:
  contents: write

jobs:
  build-apk:
    runs-on: ubuntu-latest
    defaults:
      run:
        working-directory: kame_app # 모노레포 기준 앱 폴더 경로로 수정
    steps:
      - uses: actions/checkout@v4

      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: "17"

      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true

      - name: Decode release keystore
        run: |
          echo "${{ secrets.ANDROID_KEYSTORE_BASE64 }}" | base64 --decode > android/kame-release.jks
          cat <<EOF > android/key.properties
          storePassword=${{ secrets.ANDROID_KEYSTORE_PASSWORD }}
          keyPassword=${{ secrets.ANDROID_KEY_PASSWORD }}
          keyAlias=${{ secrets.ANDROID_KEY_ALIAS }}
          storeFile=${{ github.workspace }}/kame_app/android/kame-release.jks
          EOF

      - name: Analyze & Test
        run: |
          flutter pub get
          flutter analyze --no-pub
          flutter test --no-pub

      - name: Build Universal & Split APKs
        run: |
          TAG="${GITHUB_REF_NAME}"
          flutter build apk --release --no-pub
          cp build/app/outputs/flutter-apk/app-release.apk "kame-${TAG}-universal.apk"
          cp build/app/outputs/flutter-apk/app-release.apk "kame-android-latest.apk"
          flutter build apk --release --split-per-abi --no-pub
          cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk "kame-${TAG}-arm64-v8a.apk"
          sha256sum kame-*.apk > SHA256SUMS.txt

      - name: Publish GitHub Release
        uses: softprops/action-gh-release@v2
        with:
          generate_release_notes: true
          files: |
            kame_app/kame-android-latest.apk
            kame_app/kame-*-universal.apk
            kame_app/kame-*-arm64-v8a.apk
            kame_app/SHA256SUMS.txt
```

> 같은 방식으로 Docker 서버 이미지도 태그 푸시 시 `ghcr.io/turtle5996/kame:latest`로 자동 푸시하면 사용자가 `.tar.gz` 수동 로드 없이 `docker pull`만으로 서버를 설치·업데이트할 수 있습니다.

### ④ 모바일 사용자 편의 장치 (QR 코드 · Obtainium 자동 업데이트)
- **QR 코드**: 고정 링크(`https://github.com/turtle5996/Kame-cartoon-viewer-/releases/latest/download/kame-android-latest.apk`)의 QR 코드를 README에 올리면 PC에서 문서 보다가 폰 카메라로 바로 APK를 내려받을 수 있습니다.
- **Obtainium 지원**: Android 오픈소스 업데이터 앱인 **Obtainium** 사용자는 GitHub 저장소 URL만 등록하면 새 릴리즈가 올라올 때 플레이스토어처럼 자동 업데이트 알림을 받을 수 있습니다. README에 `kame-.*-arm64-v8a\.apk` 필터 가이드를 함께 적어 두면 좋습니다.
- **장기 옵션**: 사용자가 더 늘어나면 오픈소스 스토어(**IzzyOnDroid / F-Droid**) 등록 또는 **Google Play Store**(`flutter build appbundle --release`) 배포로 확장할 수 있습니다.

---

## 9. 개발·테스트·백업 및 복원

### 서버 테스트
```sh
cd kame
cargo build --locked
cargo test --locked
node --check web/app.js
node tests/reader-navigation.cjs
python3 tests/integration.py
```

### 앱 테스트 및 수동 APK 빌드
```sh
cd kame_app
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release --no-pub
# 생성 경로: build/app/outputs/flutter-apk/app-release.apk
```

### 서버 DB 백업 및 복원
- **백업**: 관리자 **설정 → 서버 DB 백업** 또는 `/data/backups` 자동 백업 파일 보관(원본 책과 `/data/smb`는 별도 보관).
- **복원**: 서버를 중지한 뒤 복원 스크립트를 실행합니다(무결성 검사 + 기존 DB 백업 + 모든 로그인 세션 초기화).
  ```sh
  python3 scripts/restore.py /path/to/kame-backup.sqlite /path/to/data --server-stopped
  ```

---

## 10. 라이선스 및 서드파티 고지

- **프로젝트 라이선스**: [MIT License](LICENSE) (Kame 거북이 로고 및 앱 아이콘은 프로젝트 자체 창작 에셋)
- **서드파티 라이선스 고지**:
  - 서버/웹: [`THIRD-PARTY-NOTICES.md`](kame/THIRD-PARTY-NOTICES.md), [`web/vendor/PDFJS-LICENSE`](kame/web/vendor/PDFJS-LICENSE) (PDF.js Apache-2.0) 및 웹 UI 내 **오픈소스 라이선스** 대화상자
  - 앱: [`kame_app/THIRD-PARTY-NOTICES.md`](kame_app/THIRD-PARTY-NOTICES.md) 및 앱 **설정 → 앱 정보 · 오픈소스 라이선스** 화면
