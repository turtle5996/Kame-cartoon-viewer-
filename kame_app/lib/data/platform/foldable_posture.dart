import 'dart:async';
import 'package:flutter/services.dart';

enum FoldPosture { folded, unfolded }

extension FoldPostureX on FoldPosture {
  String get key => this == FoldPosture.unfolded ? 'unfolded' : 'folded';
  String get label => this == FoldPosture.unfolded ? '펼침' : '접힘';
  FoldPosture get opposite =>
      this == FoldPosture.unfolded ? FoldPosture.folded : FoldPosture.unfolded;

  static FoldPosture parse(String? raw) =>
      raw == 'unfolded' ? FoldPosture.unfolded : FoldPosture.folded;
}

enum WindowWidthClass { compact, medium, expanded }

extension WindowWidthClassX on WindowWidthClass {
  String get label {
    switch (this) {
      case WindowWidthClass.compact:
        return '좁음 (<600dp)';
      case WindowWidthClass.medium:
        return '중간 (600–839dp)';
      case WindowWidthClass.expanded:
        return '넓음 (≥840dp)';
    }
  }

  static WindowWidthClass fromWidthDp(double widthDp) {
    if (widthDp < FoldablePostureState.compactWidthBreakpointDp) {
      return WindowWidthClass.compact;
    }
    if (widthDp < FoldablePostureState.expandedWidthBreakpointDp) {
      return WindowWidthClass.medium;
    }
    return WindowWidthClass.expanded;
  }

  static WindowWidthClass parse(String? raw, double widthDp) {
    switch (raw) {
      case 'compact':
        return WindowWidthClass.compact;
      case 'medium':
        return WindowWidthClass.medium;
      case 'expanded':
        return WindowWidthClass.expanded;
      default:
        return fromWidthDp(widthDp);
    }
  }
}

/// Immutable snapshot of foldable posture + actual app window metrics.
///
/// Mirrors [FoldablePostureMonitor.PostureSnapshot] on Android so hybrid
/// classification (WindowSizeClass priority over physical FoldingFeature in
/// narrow split-screen / pop-up windows) can also be unit-tested in Dart.
class FoldablePostureState {
  static const double compactWidthBreakpointDp = 600.0;
  static const double expandedWidthBreakpointDp = 840.0;
  static const double wideInnerMinHeightDp = 500.0;

  final FoldPosture effectivePosture;
  final bool hasFoldingFeature;
  final String foldingState;
  final bool isSeparating;
  final String foldingOrientation;
  final double windowWidthDp;
  final double windowHeightDp;
  final WindowWidthClass windowSizeClass;
  final bool isInMultiWindow;
  final bool narrowMultiWindowOverride;

  const FoldablePostureState({
    required this.effectivePosture,
    this.hasFoldingFeature = false,
    this.foldingState = 'none',
    this.isSeparating = false,
    this.foldingOrientation = 'none',
    this.windowWidthDp = 0,
    this.windowHeightDp = 0,
    this.windowSizeClass = WindowWidthClass.compact,
    this.isInMultiWindow = false,
    this.narrowMultiWindowOverride = false,
  });

  const FoldablePostureState.folded()
      : effectivePosture = FoldPosture.folded,
        hasFoldingFeature = false,
        foldingState = 'none',
        isSeparating = false,
        foldingOrientation = 'none',
        windowWidthDp = 0,
        windowHeightDp = 0,
        windowSizeClass = WindowWidthClass.compact,
        isInMultiWindow = false,
        narrowMultiWindowOverride = false;

  /// Hybrid classification:
  /// 1. If the actual app window width is compact (< 600dp), ALWAYS use
  ///    [FoldPosture.folded] so split-screen or pop-up windows never squeeze
  ///    an unfolded multi-column layout.
  /// 2. Otherwise, if a physical Jetpack WindowManager [FoldingFeature] is
  ///    present (FLAT / HALF_OPENED), use [FoldPosture.unfolded].
  /// 3. Otherwise, require inner-screen height >= 500dp as well so a standard
  ///    bar phone rotated to landscape (~800x360dp) stays [FoldPosture.folded].
  factory FoldablePostureState.classify({
    required double windowWidthDp,
    required double windowHeightDp,
    bool hasFoldingFeature = false,
    String foldingState = 'none',
    bool isSeparating = false,
    String foldingOrientation = 'none',
    bool isInMultiWindow = false,
  }) {
    final widthDp = windowWidthDp.roundToDouble();
    final heightDp = windowHeightDp.roundToDouble();
    final sizeClass = WindowWidthClassX.fromWidthDp(widthDp);
    final isCompactWidth = widthDp < compactWidthBreakpointDp;
    final narrowOverride =
        isCompactWidth && (hasFoldingFeature || isInMultiWindow);
    final effective = isCompactWidth
        ? FoldPosture.folded
        : (hasFoldingFeature || heightDp >= wideInnerMinHeightDp)
            ? FoldPosture.unfolded
            : FoldPosture.folded;
    return FoldablePostureState(
      effectivePosture: effective,
      hasFoldingFeature: hasFoldingFeature,
      foldingState: foldingState,
      isSeparating: isSeparating,
      foldingOrientation: foldingOrientation,
      windowWidthDp: widthDp,
      windowHeightDp: heightDp,
      windowSizeClass: sizeClass,
      isInMultiWindow: isInMultiWindow,
      narrowMultiWindowOverride: narrowOverride,
    );
  }

  factory FoldablePostureState.fromMap(Map<Object?, Object?> raw) {
    final widthDp = ((raw['windowWidthDp'] as num?)?.toDouble() ?? 0.0)
        .roundToDouble();
    final heightDp = ((raw['windowHeightDp'] as num?)?.toDouble() ?? 0.0)
        .roundToDouble();
    final hasFeature = raw['hasFoldingFeature'] == true;
    final foldingState = (raw['foldingState'] as String?) ?? 'none';
    final isSeparating = raw['isSeparating'] == true;
    final foldingOrientation = (raw['foldingOrientation'] as String?) ?? 'none';
    final inMultiWindow = raw['isInMultiWindow'] == true;
    final computed = FoldablePostureState.classify(
      windowWidthDp: widthDp,
      windowHeightDp: heightDp,
      hasFoldingFeature: hasFeature,
      foldingState: foldingState,
      isSeparating: isSeparating,
      foldingOrientation: foldingOrientation,
      isInMultiWindow: inMultiWindow,
    );
    final rawPosture = raw['effectivePosture'] as String?;
    final rawNarrow = raw['narrowMultiWindowOverride'];
    return FoldablePostureState(
      effectivePosture: rawPosture != null
          ? FoldPostureX.parse(rawPosture)
          : computed.effectivePosture,
      hasFoldingFeature: hasFeature,
      foldingState: foldingState,
      isSeparating: isSeparating,
      foldingOrientation: foldingOrientation,
      windowWidthDp: widthDp,
      windowHeightDp: heightDp,
      windowSizeClass: WindowWidthClassX.parse(
        raw['windowSizeClass'] as String?,
        widthDp,
      ),
      isInMultiWindow: inMultiWindow,
      narrowMultiWindowOverride: rawNarrow is bool
          ? rawNarrow
          : computed.narrowMultiWindowOverride,
    );
  }

  String statusLabel() {
    final widthPart = windowWidthDp > 0 ? ' · ${windowWidthDp.round()}dp' : '';
    if (narrowMultiWindowOverride) {
      return '접힘 (분할 화면 보호$widthPart)';
    }
    if (effectivePosture == FoldPosture.unfolded) {
      if (foldingState == 'half_opened') {
        return '펼침 (반접힘$widthPart)';
      }
      return '펼침$widthPart';
    }
    return '접힘$widthPart';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FoldablePostureState &&
          effectivePosture == other.effectivePosture &&
          hasFoldingFeature == other.hasFoldingFeature &&
          foldingState == other.foldingState &&
          isSeparating == other.isSeparating &&
          foldingOrientation == other.foldingOrientation &&
          windowWidthDp == other.windowWidthDp &&
          windowHeightDp == other.windowHeightDp &&
          windowSizeClass == other.windowSizeClass &&
          isInMultiWindow == other.isInMultiWindow &&
          narrowMultiWindowOverride == other.narrowMultiWindowOverride;

  @override
  int get hashCode => Object.hash(
        effectivePosture,
        hasFoldingFeature,
        foldingState,
        isSeparating,
        foldingOrientation,
        windowWidthDp,
        windowHeightDp,
        windowSizeClass,
        isInMultiWindow,
        narrowMultiWindowOverride,
      );
}

abstract class FoldablePostureAccess {
  Future<FoldablePostureState?> currentState();
  Stream<FoldablePostureState> get changes;
}

class DeviceFoldablePostureAccess implements FoldablePostureAccess {
  static const _methodChannel = MethodChannel('dev.kame/foldable');
  static const _eventChannel = EventChannel('dev.kame/foldable_events');

  Stream<FoldablePostureState>? _cachedStream;

  @override
  Future<FoldablePostureState?> currentState() async {
    try {
      final raw = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
        'getPostureState',
      );
      if (raw == null) return null;
      return FoldablePostureState.fromMap(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Stream<FoldablePostureState> get changes {
    _cachedStream ??= _buildStream();
    return _cachedStream!;
  }

  Stream<FoldablePostureState> _buildStream() {
    return Stream<FoldablePostureState>.multi((controller) {
      StreamSubscription<dynamic>? sub;
      try {
        sub = _eventChannel.receiveBroadcastStream().listen(
          (event) {
            if (event is Map<Object?, Object?>) {
              controller.add(FoldablePostureState.fromMap(event));
            }
          },
          onError: (Object error, StackTrace st) {
            if (error is MissingPluginException || error is PlatformException) {
              return;
            }
          },
          cancelOnError: false,
        );
      } on MissingPluginException {
        controller.close();
        return;
      } on PlatformException {
        controller.close();
        return;
      }
      controller.onCancel = () => sub?.cancel();
    }, isBroadcast: true);
  }
}
