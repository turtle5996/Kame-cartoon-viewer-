import 'package:flutter/foundation.dart';

bool _kameLicensesRegistered = false;

void registerKameLicenses() {
  if (_kameLicensesRegistered) return;
  _kameLicensesRegistered = true;
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(
      ['Kame'],
      '''MIT License

Copyright (c) 2026 Kame Contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.''',
    );
    yield const LicenseEntryWithLineBreaks(
      ['com.hierynomus:smbj'],
      '''Apache License, Version 2.0
https://www.apache.org/licenses/LICENSE-2.0

Used on Android for native SMB2/3 client access.''',
    );
    yield const LicenseEntryWithLineBreaks(
      ['com.rapid7.client:dcerpc'],
      '''MIT License

Used on Android alongside smbj for SMB share enumeration (SRVSVC).''',
    );
    yield const LicenseEntryWithLineBreaks(
      ['org.slf4j:slf4j-nop'],
      '''MIT License

Copyright (c) 2004-2024 QOS.ch Sarl (Switzerland)''',
    );
    yield const LicenseEntryWithLineBreaks(
      ['Bouncy Castle Crypto (org.bouncycastle)'],
      '''MIT-style License (The Bouncy Castle License)
Copyright (c) 2000-2024 The Legion of the Bouncy Castle Inc. (https://www.bouncycastle.org)''',
    );
    yield const LicenseEntryWithLineBreaks(
      ['PDFium (via pdfrx)'],
      '''Apache License 2.0 / BSD-3-Clause
Copyright 2014 The PDFium Authors.''',
    );
    yield const LicenseEntryWithLineBreaks(
      ['androidx.window:window', 'androidx.lifecycle:lifecycle-runtime-ktx'],
      '''Apache License, Version 2.0
https://www.apache.org/licenses/LICENSE-2.0

Used on Android for Jetpack WindowManager foldable posture detection and lifecycle-safe Flow collection.''',
    );
    yield const LicenseEntryWithLineBreaks(
      ['org.jetbrains.kotlinx:kotlinx-coroutines-android'],
      '''Apache License, Version 2.0
https://www.apache.org/licenses/LICENSE-2.0

Used on Android for structured concurrency and debounced foldable layout collection.''',
    );
  });
}
