# Kame Flutter App

Android를 우선 지원하는 독립 Flutter 독서 앱입니다. Kame 웹과 같은 서재·검색·이어읽기·읽기 설정 UI 흐름을 제공하며, 저장소와 플랫폼 접근을 분리해 iOS 확장이 가능한 구조입니다.

## 시작 모드

- **로컬 서재**: 오프라인 SQLite에 서재·설정·진행도를 저장합니다. Android SAF로 폰 폴더 접근 권한을 유지하거나 **설정 → SMB 저장소 연결**에서 네트워크 공유(SMB2/3)의 책을 앱 내부 폴더로 내려받아 읽을 수 있습니다. `file_picker` 파일 가져오기도 지원합니다. SMB 아이디·비밀번호는 저장하지 않으며 다시 내려받기 시 다시 입력합니다. `scan_cache`로 크기·수정시각(`mtime`)과 폴더 항목 메타 지문이 바뀐 파일만 다시 해싱하고, CBZ/ZIP/EPUB은 스트리밍으로 중앙 디렉터리·표지만 추출해 재스캔 속도를 높입니다. 연결된 폴더에서 사라진 책 파일은 다음 스캔 시 서재에서 자동으로 제거되며, 연결이 끊기거나 해제된 폴더·자료도 서재 목록에 남지 않고 자동 정리됩니다(읽던 진행도는 DB에 보존되어 같은 폴더를 다시 연결하면 이어 읽기가 복원됨). 저장소 제거/연결 해제 시에는 앱 관리 복사본만 삭제하고 원본 폴더·서버 책과 읽기 기록은 보존합니다.
- **Kame 웹서버 연결**: 서버 주소와 계정으로 `/api/*`에 연결합니다. 로그인 기억하기를 선택하면 쿠키를 보안 저장소에 보존합니다. 서버 모드의 책 열람에는 서버 연결이 필요합니다.

## 형식과 리더

CBZ/ZIP, DRM-free EPUB(EPUB 2/3 표지·목차·텍스트/삽화 통합 뷰어), PDF, 이미지 폴더, TXT(UTF-8/UTF-16/CP949)를 지원합니다. 화면 맞춤, 한쪽/두쪽/자동 배치(가로 화면에서 두쪽), 가로로 긴 페이지 단독 표시, **짝 맞추기**(+1쪽 보정, 책별 저장 및 화 이동 시 초기화), 화면 이동 방식(`none`/`slide`/`curl` 페이지 넘김 및 **세로 스크롤**), 드래그 넘김, TXT 내부 쪽/비율 탐색, 진행도 저장을 제공합니다. `완독` 탭에서는 폴더 안의 모든 화를 완독한(100%) 시리즈 폴더만 카드로 표시하며, 누르면 해당 폴더의 화 목록으로 이동합니다(폴더에 속하지 않은 단독 책은 개별 표시). 세로 스크롤에서는 웹툰/이미지 0px 연속 스크롤, 끝부분 화 이동 카드, HUD `페이지로 보기` 복귀를 지원합니다. 회전 잠금은 앱 리더에만 적용하며 리더 종료 시 해제합니다.

## 읽기 설정 범위

메인 설정은 전역 기본값입니다. 리더 설정의 페이지 구성·**첫 페이지 보기**(`두 쪽부터 시작` / `첫 페이지 1쪽만 (표지)`)·방향·화면 이동 방식·회전 잠금·**네비바 표시**(`터치 시 표시` / `상시 표시`)·글자 크기·줄 간격은 열린 책의 폴더 전체에 적용됩니다. 폴더가 없는 단독 책은 그 책에만 적용됩니다. 화면 테마는 항상 전역이며, 리더의 **전역 기본값으로 되돌리기**는 해당 책 범위의 오버라이드만 지웁니다. `상시 표시`에서는 상·하단 바가 콘텐츠 위·아래에 고정되어 본문을 가리지 않으며, `터치 시 표시`에서는 플로팅 오버레이가 중앙 터치로 토글되고 3초 뒤 자동으로 숨겨집니다. 서버와 로컬 SQLite는 `folderSettings` 맵을 포함한 같은 JSON 계약을 사용합니다.

## 구조와 iOS 확장

`lib/core`는 상태·모델·탐색·텍스트 디코딩, `lib/data/repository`는 로컬 SQLite와 서버 구현, `lib/ui`는 화면·테마를 담당합니다. `LocalFolderAccess`와 `LocalSmbAccess`가 플랫폼 접근 경계이며 Android 구현은 `MainActivity.kt`의 SAF 채널과 `LocalSmb.kt`(`smbj`)를 사용합니다.

iOS는 현재 파일 가져오기 경로를 사용하며 로컬 SMB 네이티브 채널은 미구현입니다(`UnsupportedError` 안내). 지속 폴더 접근은 `LocalFolderAccess`에 security-scoped bookmarks 구현을, 로컬 SMB는 `LocalSmbAccess` 네이티브 채널(`lib/data/platform/local_smb_access.dart`)을 추가해 확장할 수 있습니다. 실제 배포에는 `ios/Runner/Info.plist`의 문서·네트워크·방향 설정 검토, Xcode의 팀·서명·플러그인 설정과 기기 검증이 필요합니다. iOS Xcode 빌드는 검증하지 않았습니다.

## 테스트와 APK

Flutter SDK와 Android SDK/JDK가 설치된 환경에서:

```sh
cd kame_app
flutter pub get # 최초 의존성 설치 시
flutter analyze --no-pub
flutter test --no-pub
JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home" ANDROID_HOME="$HOME/Library/Android/sdk" flutter build apk --release --no-pub
```

APK: `build/app/outputs/flutter-apk/app-release.apk`. Play 스토어 등 공개 배포 시에는 [`android/key.properties.example`](android/key.properties.example)을 복사해 `android/key.properties`와 정식 release keystore(`.jks`)를 설정한 뒤 `flutter build appbundle --release` 또는 `flutter build apk --release`를 실행하세요(`key.properties`가 없으면 로컬 테스트용 debug 키로 fallback 서명됨). `AndroidManifest.xml`은 SAF 기반이므로 광범위 미디어/저장소 권한을 요구하지 않으며 `android:allowBackup="false"`로 로컬 DB 자동 백업을 비활성화했습니다.

## 라이선스 및 오픈소스 고지

- 프로젝트 라이선스: [LICENSE](LICENSE) (MIT License) · 상세 고지: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)
- 앱 내 **설정 → 앱 정보 · 오픈소스 라이선스 → 오픈소스 라이선스 보기**에서 Flutter/Dart 패키지 및 Android 네이티브(`smbj`, `dcerpc`, `slf4j`, `BouncyCastle`, `PDFium`) 라이선스를 확인할 수 있습니다.

## 검증 현황

자동 검사 36개가 통과했고, Kame 거북이 로고 에셋(`assets/images/kame_logo.png`), Android 적응형/레거시 런처 아이콘(`mipmap-*`), iOS AppIcon 세트 및 오픈소스 라이선스 화면(`showLicensePage`) 반영 후 Android 에뮬레이터(`medium_phone`, API 36)에서 실행·로고 표시, 로컬 SAF·CBZ/TXT·전환·세로 스크롤(웹툰 CBZ/TXT·끝 카드·`페이지로 보기` 전환)·네비바 표시(`터치 시 표시`/`상시 표시` 고정 바)·회전 잠금·폴더별 읽기 설정(`첫 페이지 보기`)·`짝 맞추기`·리뉴얼된 로그인/서재/플로팅 HUD/설정 화면 및 SMB 1단계 TCP/2단계 네이티브 `smbj` 로드 실동작을 확인했으며, 실제 SMB2/3 서버 내려받기·실기기 SAF/터치/회전/PDF 및 실서버 연결은 별도 확인이 필요합니다.
