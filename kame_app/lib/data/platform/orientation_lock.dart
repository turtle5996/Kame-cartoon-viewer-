import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel orientationChannel = MethodChannel('dev.kame/orientation');

const List<DeviceOrientation> appDefaultOrientations = [
  DeviceOrientation.portraitUp,
  DeviceOrientation.landscapeLeft,
  DeviceOrientation.landscapeRight,
];

List<DeviceOrientation> readerOrientations(String lock, {Size? size}) =>
    switch (lock) {
      'portrait' => const [DeviceOrientation.portraitUp],
      'landscape' => const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      'locked' => (size != null && size.width > size.height)
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [DeviceOrientation.portraitUp],
      _ => appDefaultOrientations,
    };

String normalizeOrientationMode(String lock) => switch (lock) {
      'locked' || 'portrait' || 'landscape' => lock,
      _ => 'auto',
    };

Future<void> applyAppOrientation(
  String orientationLock, {
  Size? size,
  bool? useNativeChannel,
}) async {
  final mode = normalizeOrientationMode(orientationLock);
  final nativeAndroid = useNativeChannel ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
  if (nativeAndroid) {
    try {
      await orientationChannel.invokeMethod<void>(
        'setOrientationMode',
        {'mode': mode},
      );
      return;
    } on MissingPluginException {
      // Widget tests without a mocked native channel fall back to SystemChrome.
    }
  }
  await SystemChrome.setPreferredOrientations(
    readerOrientations(mode, size: size),
  );
}
