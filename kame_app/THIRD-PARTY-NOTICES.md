# Third-Party Notices (Kame App)

Kame Flutter app (`lib/`, `android/`, `ios/`) is licensed under the [MIT License](LICENSE).
The Kame turtle brand marks (`assets/images/kame_logo.png` and platform launcher icons) were created specifically for this project.

## 1. Flutter & Dart Packages (`pubspec.yaml` / `pubspec.lock`)

Full licenses for Dart/Flutter packages are also viewable inside the app under **설정 → 앱 정보 · 오픈소스 라이선스 → 오픈소스 라이선스 보기**.

Key direct dependencies:
- `flutter` SDK (BSD-3-Clause)
- `cupertino_icons` (MIT)
- `http` (BSD-3-Clause)
- `cookie_jar` (MIT)
- `path` (BSD-3-Clause)
- `path_provider` (BSD-3-Clause)
- `sqflite` (MIT; `sqlite3` is Public Domain)
- `archive` (MIT)
- `crypto` (BSD-3-Clause)
- `unorm_dart` (MIT)
- `charset` (BSD-3-Clause / MIT)
- `pdfrx` (MIT) — bundles PDFium (Apache-2.0 / BSD-3-Clause)
- `file_picker` (MIT)
- `flutter_secure_storage` (BSD-3-Clause)

## 2. Android Native Dependencies (`android/app/build.gradle.kts`)

- `com.hierynomus:smbj` 0.14.0 (Apache License 2.0)
- `com.rapid7.client:dcerpc` 0.12.13 (MIT License)
- `org.slf4j:slf4j-nop` 2.0.17 (MIT License)
- `org.bouncycastle:bcprov-*` (MIT-style Bouncy Castle License, transitive via `smbj`)
- `androidx.window:window` 1.3.0 (Apache License 2.0)
- `androidx.lifecycle:lifecycle-runtime-ktx` 2.8.7 (Apache License 2.0)
- `org.jetbrains.kotlinx:kotlinx-coroutines-android` 1.9.0 (Apache License 2.0)
