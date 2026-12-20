import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../data/platform/foldable_posture.dart';
import '../data/platform/local_folder_access.dart';
import '../data/platform/local_smb_access.dart';
import '../data/platform/orientation_lock.dart';
import '../data/repository/library_repository.dart';
import '../data/repository/local_library_repository.dart';
import '../data/repository/server_library_repository.dart';
import 'models.dart';

class AppController extends ChangeNotifier {
  static const foldableProfilesKey = 'foldable_profiles_v1';

  final LocalLibraryRepository local;
  final LocalFolderAccess folders;
  final LocalSmbAccess smb;
  final FoldablePostureAccess foldable;
  final FlutterSecureStorage secure;
  final Duration postureDebounce;

  LibraryMode? mode;
  LibraryRepository? repository;
  List<Book> books = [];
  Map<String, dynamic> me = {};
  String serverUrl = '';

  bool foldableProfilesEnabled = true;
  bool _foldableProfilesLoaded = false;
  bool _hasSavedFoldableProfiles = false;
  ReaderSettings _foldedSettings = ReaderSettings();
  ReaderSettings _unfoldedSettings = ReaderSettings();
  FoldablePostureState postureState = const FoldablePostureState.folded();

  StreamSubscription<FoldablePostureState>? _postureSub;
  Timer? _postureDebounceTimer;
  FoldablePostureState? _pendingPosture;
  bool _disposed = false;

  AppController(
    this.local, {
    LocalFolderAccess? folders,
    LocalSmbAccess? smb,
    FoldablePostureAccess? foldable,
    this.secure = const FlutterSecureStorage(),
    this.postureDebounce = const Duration(milliseconds: 160),
  })  : folders = folders ?? DeviceLocalFolderAccess(),
        smb = smb ?? DeviceLocalSmbAccess(),
        foldable = foldable ?? DeviceFoldablePostureAccess();

  FoldPosture get activePosture => foldableProfilesEnabled
      ? postureState.effectivePosture
      : FoldPosture.folded;

  ReaderSettings get settings => activePosture == FoldPosture.unfolded
      ? _unfoldedSettings
      : _foldedSettings;

  set settings(ReaderSettings value) {
    if (activePosture == FoldPosture.unfolded) {
      _unfoldedSettings = value;
    } else {
      _foldedSettings = value;
    }
  }

  ReaderSettings settingsForPosture(FoldPosture posture) =>
      posture == FoldPosture.unfolded ? _unfoldedSettings : _foldedSettings;

  final _covers = <String, Future<Uint8List?>>{};

  static bool _looksLikeImage(Uint8List bytes) {
    if (bytes.length < 4) return false;
    // JPEG, PNG, GIF, BMP, WebP (RIFF....WEBP)
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return true;
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    if (bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return true;
    }
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) return true;
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    return false;
  }

  Future<Uint8List?> loadCover(Book book) {
    final key = '${identityHashCode(repository)}:${book.id}:${book.cover}';
    final cached = _covers.remove(key);
    if (cached != null) {
      _covers[key] = cached;
      return cached;
    }
    final result = () async {
      try {
        if (mode == LibraryMode.local) return await local.cover(book.id);
        if (book.kind == 'pdf' || book.kind == 'txt' || !book.available) {
          return null;
        }
        final bytes = await repository?.page(book.id, book.cover);
        if (book.kind == 'epub' && bytes != null && !_looksLikeImage(bytes)) {
          return null;
        }
        return bytes;
      } catch (_) {
        return null;
      }
    }();
    _covers[key] = result;
    if (_covers.length > 150) _covers.remove(_covers.keys.first);
    return result;
  }

  Future<void> removeLocalSource(LocalFolderSource source) async {
    await local.removeSource(source.id);
    await folders.cleanup(source);
    _covers.clear();
    if (repository != null) await refresh();
  }

  Future<void> _ensureFoldableProfilesLoaded(ReaderSettings fallback) async {
    if (_foldableProfilesLoaded) return;
    _foldableProfilesLoaded = true;
    final raw = await local.getValue(foldableProfilesKey);
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      foldableProfilesEnabled = map['enabled'] != false;
      final foldedRaw = map['folded'];
      final unfoldedRaw = map['unfolded'];
      _foldedSettings = foldedRaw is Map
          ? ReaderSettings.fromJson(Map<String, dynamic>.from(foldedRaw))
          : fallback.clone();
      _unfoldedSettings = unfoldedRaw is Map
          ? ReaderSettings.fromJson(Map<String, dynamic>.from(unfoldedRaw))
          : _foldedSettings.clone();
      _hasSavedFoldableProfiles = true;
      return;
    }
    _foldedSettings = fallback.clone();
    _unfoldedSettings = fallback.clone();
    _hasSavedFoldableProfiles = false;
  }

  Future<void> _startPostureMonitoring() async {
    if (_disposed) return;
    final initial = await foldable.currentState();
    if (_disposed) return;
    if (initial != null) {
      handlePostureState(initial, immediate: true);
    }
    await _postureSub?.cancel();
    if (_disposed) return;
    _postureSub = foldable.changes.listen(
      (state) => handlePostureState(state),
      onError: (_) {},
    );
  }

  /// Applies a foldable posture update purely from in-memory cached profiles
  /// (zero disk I/O during fold/unfold animations) with rapid-toggle debounce.
  void handlePostureState(
    FoldablePostureState next, {
    bool immediate = false,
  }) {
    if (_disposed) return;
    if (immediate || postureDebounce <= Duration.zero) {
      _postureDebounceTimer?.cancel();
      _postureDebounceTimer = null;
      _pendingPosture = null;
      _commitPostureState(next);
      return;
    }
    if (next == postureState) {
      _postureDebounceTimer?.cancel();
      _postureDebounceTimer = null;
      _pendingPosture = null;
      return;
    }
    if (_pendingPosture == next && (_postureDebounceTimer?.isActive ?? false)) {
      return;
    }
    _pendingPosture = next;
    _postureDebounceTimer?.cancel();
    _postureDebounceTimer = Timer(postureDebounce, () {
      final settled = _pendingPosture;
      _pendingPosture = null;
      _postureDebounceTimer = null;
      if (_disposed || settled == null) return;
      _commitPostureState(settled);
    });
  }

  void _commitPostureState(FoldablePostureState next) {
    if (_disposed || next == postureState) return;
    final prevPosture = activePosture;
    final prevOrientationLock = settings.orientationLock;
    postureState = next;
    final nextOrientationLock = settings.orientationLock;
    if (nextOrientationLock != prevOrientationLock ||
        activePosture != prevPosture) {
      unawaited(applyAppOrientation(nextOrientationLock));
    }
    notifyListeners();
  }

  bool _persistingProfiles = false;
  bool _profilesDirty = false;

  bool get _shouldPersistFoldableProfiles =>
      _foldableProfilesLoaded ||
      _hasSavedFoldableProfiles ||
      mode != null ||
      identical(repository, local);

  Future<void> _persistFoldableProfiles() async {
    _hasSavedFoldableProfiles = true;
    _profilesDirty = true;
    if (_persistingProfiles) return;
    _persistingProfiles = true;
    try {
      while (_profilesDirty && !_disposed) {
        _profilesDirty = false;
        await local.setValue(foldableProfilesKey, {
          'enabled': foldableProfilesEnabled,
          'folded': _foldedSettings.toJson(),
          'unfolded': _unfoldedSettings.toJson(),
        });
      }
    } finally {
      _persistingProfiles = false;
    }
  }

  Future<void> initialize() async {
    serverUrl = await local.getValue('serverUrl') ?? '';
    final baseSettings = await local.settings();
    await _ensureFoldableProfilesLoaded(baseSettings);
    await _startPostureMonitoring();
    final saved = await local.getValue('mode');
    if (saved == 'local') {
      await useLocal();
    } else if (saved == 'server' && serverUrl.isNotEmpty) {
      try {
        final repo = server(serverUrl, true);
        final raw = await secure.read(key: 'session:$serverUrl');
        if (raw != null) {
          await repo.restoreCookies(List<String>.from(jsonDecode(raw)));
        }
        await useServer(repo);
      } catch (_) {
        mode = null;
        repository = null;
      }
    }
    notifyListeners();
  }

  ServerLibraryRepository server(String url, bool remember) =>
      ServerLibraryRepository(
        url,
        persistCookies: (cookies) async {
          final key = 'session:${SavedServer.normalize(url)}';
          if (remember && cookies.isNotEmpty) {
            await secure.write(key: key, value: jsonEncode(cookies));
          } else {
            await secure.delete(key: key);
          }
        },
      );

  Future<void> useLocal() async {
    mode = LibraryMode.local;
    repository = local;
    me = {'username': '기기 내부 서재', 'admin': false};
    final base = await local.settings();
    await _ensureFoldableProfilesLoaded(base);
    if (!_hasSavedFoldableProfiles) {
      _foldedSettings = base.clone();
      _unfoldedSettings = base.clone();
    }
    await local.setValue('mode', 'local');
    await refresh();
  }

  Future<void> useServer(ServerLibraryRepository repo) async {
    final user = await repo.me();
    final prefs = await repo.settings();
    final list = await repo.books();
    await _ensureFoldableProfilesLoaded(prefs);
    serverUrl = repo.baseUrl;
    await local.setValue('serverUrl', serverUrl);
    await local.setValue('mode', 'server');
    mode = LibraryMode.server;
    repository = repo;
    me = user;
    if (!_hasSavedFoldableProfiles || !foldableProfilesEnabled) {
      _foldedSettings = prefs.clone();
      _unfoldedSettings = prefs.clone();
    }
    books = list;
    notifyListeners();
  }

  Future<void> chooseMode() async {
    mode = null;
    repository = null;
    books = [];
    _covers.clear();
    await local.setValue('mode', null);
    notifyListeners();
  }

  Future<void> refresh() async {
    books = await repository!.books();
    notifyListeners();
  }

  void changed() => notifyListeners();

  Future<void> saveSettings({FoldPosture? targetPosture}) async {
    final target = targetPosture ?? activePosture;
    if (!foldableProfilesEnabled) {
      final active = settingsForPosture(target);
      _foldedSettings = active.clone();
      _unfoldedSettings = active.clone();
    }
    notifyListeners();
    final repo = repository;
    if (repo != null && target == activePosture) {
      await repo.saveSettings(settings);
    }
    if (_shouldPersistFoldableProfiles) {
      await _persistFoldableProfiles();
    }
  }

  Future<void> setFoldableProfilesEnabled(bool enabled) async {
    if (foldableProfilesEnabled == enabled) return;
    final prevOrientationLock = settings.orientationLock;
    final prevActive = settings.clone();
    foldableProfilesEnabled = enabled;
    if (!enabled) {
      _foldedSettings = prevActive;
    } else if (!_hasSavedFoldableProfiles) {
      _unfoldedSettings = _foldedSettings.clone();
    }
    final nextOrientationLock = settings.orientationLock;
    notifyListeners();
    if (nextOrientationLock != prevOrientationLock) {
      unawaited(applyAppOrientation(nextOrientationLock));
    }
    final repo = repository;
    if (repo != null) {
      await repo.saveSettings(settings);
    }
    await _persistFoldableProfiles();
  }

  Future<void> copyPostureSettings({
    required FoldPosture from,
    required FoldPosture to,
  }) async {
    if (from == to) return;
    final prevOrientationLock = settings.orientationLock;
    final copied = settingsForPosture(from).clone();
    if (to == FoldPosture.unfolded) {
      _unfoldedSettings = copied;
    } else {
      _foldedSettings = copied;
    }
    final nextOrientationLock = settings.orientationLock;
    notifyListeners();
    if (nextOrientationLock != prevOrientationLock) {
      unawaited(applyAppOrientation(nextOrientationLock));
    }
    final repo = repository;
    if (repo != null && to == activePosture) {
      await repo.saveSettings(settings);
    }
    await _persistFoldableProfiles();
  }

  Future<void> scan() async {
    final disconnected = <String>{};
    final refreshErrors = <String>[];
    if (mode == LibraryMode.local) {
      for (final source in await local.sources()) {
        try {
          await folders.refresh(source);
        } catch (e) {
          disconnected.add(source.id);
          refreshErrors.add('${source.name}: $e');
        }
      }
    }
    Object? scanError;
    try {
      if (mode == LibraryMode.local && repository == local) {
        await local.scan(disconnectedSourceIds: disconnected);
      } else {
        await repository!.scan();
      }
    } catch (e) {
      scanError = e;
    } finally {
      await refresh();
    }
    if (refreshErrors.isNotEmpty || scanError != null) {
      final parts = <String>[
        ...refreshErrors,
        if (scanError != null) '$scanError',
      ];
      throw StateError(parts.join('\n'));
    }
  }

  Future<void> logout({bool all = false}) async {
    if (repository is ServerLibraryRepository) {
      await (repository as ServerLibraryRepository).logout(all: all);
    }
    await chooseMode();
  }

  @override
  void dispose() {
    _disposed = true;
    _postureDebounceTimer?.cancel();
    _postureDebounceTimer = null;
    _pendingPosture = null;
    unawaited(_postureSub?.cancel());
    _postureSub = null;
    super.dispose();
  }
}
