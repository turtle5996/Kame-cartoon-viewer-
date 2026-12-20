import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../../core/app_controller.dart';
import '../../core/licenses.dart';
import '../../core/models.dart';
import '../../data/platform/foldable_posture.dart';
import '../../data/platform/orientation_lock.dart';
import '../../data/repository/server_library_repository.dart';
import '../theme/kame_theme.dart';
import 'home_shell.dart';

class _SegPills extends StatelessWidget {
  final String title;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onSelected;
  const _SegPills({
    required this.title,
    required this.value,
    required this.options,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final c = KameColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: c.bg,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: c.line),
            ),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: options.entries.map((e) {
                final selected = e.key == value;
                return Material(
                  color: selected ? c.surface : Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                    side: BorderSide(
                      color: selected
                          ? c.blue.withValues(alpha: 0.35)
                          : Colors.transparent,
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(9),
                    onTap: () => onSelected(e.key),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Text(
                        e.value,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? c.blue : c.muted,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}

class ReadingSettings extends StatelessWidget {
  final AppController controller;
  final Book? book;
  final FoldPosture? editPosture;
  final VoidCallback? onChanged;
  const ReadingSettings({
    super.key,
    required this.controller,
    this.book,
    this.editPosture,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final c = KameColors.of(context);
    final targetPosture = editPosture ?? controller.activePosture;
    final global = editPosture != null
        ? controller.settingsForPosture(editPosture!)
        : controller.settings;
    final current = global.effectiveFor(book);
    void persistNow() => reportAction(
          context,
          () => controller.saveSettings(targetPosture: targetPosture),
        );
    void update(String key, dynamic value, {bool persist = true}) {
      if (book != null && key != 'theme') {
        global.setBookSetting(book!, key, value);
      } else {
        switch (key) {
          case 'theme':
            global.theme = value;
          case 'spread':
            global.spread = value;
          case 'coverSingle':
            global.coverSingle = value;
          case 'direction':
            global.direction = value;
          case 'transition':
            global.transition = value;
          case 'orientationLock':
            global.orientationLock = value;
          case 'alwaysShowChrome':
            global.alwaysShowChrome = value;
          case 'font':
            global.font = value;
          case 'line':
            global.line = value;
        }
      }
      controller.changed();
      if (book == null &&
          key == 'orientationLock' &&
          targetPosture == controller.activePosture) {
        unawaited(
          applyAppOrientation(
            global.orientationLock,
            size: MediaQuery.maybeSizeOf(context),
          ),
        );
      }
      onChanged?.call();
      if (persist) persistNow();
    }

    Widget select(
      String title,
      String key,
      String value,
      Map<String, String> values,
    ) =>
        _SegPills(
          title: title,
          value: value,
          options: values,
          onSelected: (v) => update(
            key,
            (key == 'coverSingle' || key == 'alwaysShowChrome')
                ? v == 'true'
                : key == 'line'
                    ? double.parse(v)
                    : v,
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (book != null)
          Container(
            margin: const EdgeInsets.only(bottom: 18),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.soft,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.blue.withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  book!.folder.isEmpty
                      ? '이 책 전용 설정 · ${book!.title}'
                      : '이 폴더 전용 설정 · ${book!.folder.last}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  controller.foldableProfilesEnabled
                      ? '테마만 전역 유지 · 현재 ${controller.postureState.statusLabel()} 프로필'
                      : '테마만 전역 유지',
                  style: TextStyle(fontSize: 12, color: c.muted),
                ),
                const SizedBox(height: 6),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 34),
                  ),
                  onPressed: global.hasOverride(book!)
                      ? () {
                          global.clearBookOverride(book!);
                          controller.changed();
                          onChanged?.call();
                          persistNow();
                        }
                      : null,
                  child: const Text('전역 기본값으로 되돌리기'),
                ),
              ],
            ),
          ),
        select('화면 테마', 'theme', global.theme, {
          'light': '라이트 · 푸른 하늘',
          'dark': '다크 · 깊은 바다',
        }),
        select('페이지 구성', 'spread', current.spread, {
          'auto': '화면에 맞게 자동 (가로 > 세로)',
          'single': '한쪽 보기',
          'double': '두쪽 보기',
        }),
        select('첫 페이지 보기', 'coverSingle', current.coverSingle.toString(), {
          'false': '두 쪽부터 시작',
          'true': '첫 페이지 1쪽만 (표지)',
        }),
        select('읽는 방향', 'direction', current.direction, {
          'ltr': '왼쪽 → 오른쪽',
          'rtl': '오른쪽 → 왼쪽',
        }),
        select('화면 이동 방식', 'transition', current.transition, {
          'none': '없음 (바로 전환)',
          'slide': '슬라이드',
          'curl': '책장 넘김 (책처럼 접힘)',
          'scroll': '세로 스크롤',
        }),
        select('화면 회전', 'orientationLock', current.orientationLock, {
          'auto': '자동 회전',
          'portrait': '세로 고정',
          'landscape': '가로 고정',
          'locked': '현재 방향 고정',
        }),
        select('네비바 표시', 'alwaysShowChrome', current.alwaysShowChrome.toString(), {
          'false': '터치 시 표시',
          'true': '상시 표시',
        }),
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    '글자 크기',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: c.soft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${current.font.round()}px',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: c.blue,
                      ),
                    ),
                  ),
                ],
              ),
              Slider(
                value: current.font,
                min: 14,
                max: 32,
                divisions: 18,
                onChanged: (v) => update('font', v, persist: false),
                onChangeEnd: (_) => persistNow(),
              ),
            ],
          ),
        ),
        select('줄 간격', 'line', current.line.toString(), {
          '1.5': '좁게',
          '1.9': '보통',
          '2.3': '넓게',
        }),
      ],
    );
  }
}

class SettingsScreen extends StatefulWidget {
  final AppController controller;
  const SettingsScreen({super.key, required this.controller});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppController get a => widget.controller;
  List<LocalFolderSource> sources = [];
  List<dynamic> libraries = [], users = [];
  bool busy = false;
  String? error;
  final fields = <String, TextEditingController>{};
  int smbStage = 0, epoch = 0;
  List<String> shares = [];
  String? share;
  bool manualShare = false;
  FoldPosture? _manualEditPosture;
  late FoldPosture _lastObservedPosture;

  TextEditingController field(String key) => fields.putIfAbsent(
        key,
        () => TextEditingController(text: key == 'port' ? '445' : ''),
      );

  @override
  void initState() {
    super.initState();
    _lastObservedPosture = a.activePosture;
    a.addListener(_onControllerChanged);
    load();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (a.activePosture != _lastObservedPosture) {
      _lastObservedPosture = a.activePosture;
      _manualEditPosture = null;
    }
    setState(() {});
  }

  @override
  void dispose() {
    a.removeListener(_onControllerChanged);
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    try {
      if (a.mode == LibraryMode.local) {
        sources = await a.local.sources();
      } else if (a.me['admin'] == true) {
        final r = a.repository as ServerLibraryRepository;
        libraries = await r.api('/libraries');
        users = await r.api('/users');
      }
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
      await load();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> call(
    String path,
    String method,
    Map<String, dynamic>? body,
  ) async {
    await (a.repository as ServerLibraryRepository)
        .api(path, method: method, body: body);
  }

  Widget input(
    String key,
    String label, {
    bool secret = false,
    void Function(String)? changed,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: field(key),
          obscureText: secret,
          decoration: InputDecoration(labelText: label),
          onChanged: changed,
        ),
      );

  Widget button(String label, Future<void> Function() action) => Padding(
        padding: const EdgeInsets.only(right: 8, bottom: 8),
        child: OutlinedButton(
          onPressed: busy ? null : () => run(action),
          child: Text(label),
        ),
      );

  Widget card(String title, List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 16),
              ...children,
            ],
          ),
        ),
      );

  Widget _pill(String label, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg),
        ),
      );

  Widget _buildFoldableProfileSection(
    KameColors c,
    FoldPosture editingPosture,
  ) {
    final posture = a.postureState;
    final enabled = a.foldableProfilesEnabled;
    final statusBg = posture.narrowMultiWindowOverride
        ? c.warnBg
        : posture.effectivePosture == FoldPosture.unfolded
            ? c.okBg
            : c.soft;
    final statusFg = posture.narrowMultiWindowOverride
        ? c.warnText
        : posture.effectivePosture == FoldPosture.unfolded
            ? c.okText
            : c.blue;

    Widget postureTab(FoldPosture target) {
      final selected = editingPosture == target;
      final isLive = a.activePosture == target;
      return Expanded(
        child: Material(
          color: selected ? c.surface : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
            side: BorderSide(
              color: selected
                  ? c.blue.withValues(alpha: 0.35)
                  : Colors.transparent,
            ),
          ),
          child: InkWell(
            key: ValueKey('foldable-tab-${target.key}'),
            borderRadius: BorderRadius.circular(9),
            onTap: () => setState(() => _manualEditPosture = target),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Text(
                '${target.label} 상태 설정${isLive ? ' · 현재' : ''}',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? c.blue : c.muted,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                '폴더블 화면별 설정',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              _pill(
                '현재: ${posture.statusLabel()}',
                statusBg,
                statusFg,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '접힘(좁은 화면·분할 화면 포함)과 펼침(넓은 화면)의 읽기 설정을 각각 저장해 전환 시 지연 없이 바로 적용합니다.',
            style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.45),
          ),
          const SizedBox(height: 10),
          Material(
            color: c.bg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: c.line),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => reportAction(
                context,
                () => a.setFoldableProfilesEnabled(!enabled),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '접힘 / 펼침 설정 따로 저장',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            enabled
                                ? '켜짐 · 힌지·창 너비에 맞춰 프로필 자동 전환'
                                : '꺼짐 · 모든 화면에서 동일한 단일 설정 사용',
                            style: TextStyle(fontSize: 12, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      key: const ValueKey('foldable-profiles-switch'),
                      value: enabled,
                      onChanged: (on) => reportAction(
                        context,
                        () => a.setFoldableProfilesEnabled(on),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (enabled) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: c.bg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.line),
              ),
              child: Row(
                children: [
                  postureTab(FoldPosture.folded),
                  const SizedBox(width: 6),
                  postureTab(FoldPosture.unfolded),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const ValueKey('foldable-copy-button'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 34),
                ),
                onPressed: () => reportAction(
                  context,
                  () => a.copyPostureSettings(
                    from: editingPosture,
                    to: editingPosture.opposite,
                  ),
                ),
                child: Text(
                  '${editingPosture.opposite.label} 상태에 이 설정 복사',
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KameColors.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          '설정',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '나에게 맞는 서재와 읽기 환경',
          style: TextStyle(color: c.muted),
        ),
        const SizedBox(height: 20),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.error.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color:
                    Theme.of(context).colorScheme.error.withValues(alpha: 0.35),
              ),
            ),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        card('읽기 기본 설정', [
          _buildFoldableProfileSection(
            c,
            a.foldableProfilesEnabled
                ? (_manualEditPosture ?? a.activePosture)
                : FoldPosture.folded,
          ),
          ReadingSettings(
            controller: a,
            editPosture: a.foldableProfilesEnabled
                ? (_manualEditPosture ?? a.activePosture)
                : FoldPosture.folded,
            onChanged: () => setState(() {}),
          ),
        ]),
        if (a.mode == LibraryMode.local) ...[
          card('로컬 서재 · 연결한 폰 폴더', [
            Text(
              '폴더 접근 권한을 유지하고 앱 내부에 사본을 저장합니다. 다시 스캔하면 원본의 변경을 반영합니다. 저장 공간이 부족하면 파일 가져오기를 사용하세요.',
              style: TextStyle(color: c.muted, fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: 16),
            for (final s in sources)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: c.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Builder(
                          builder: (_) {
                            final connected = Directory(s.path).existsSync();
                            return _pill(
                              !connected
                                  ? '● 연결 끊김'
                                  : s.kind == 'smb'
                                      ? '● 사본 준비됨'
                                      : '● 연결됨',
                              connected ? c.okBg : c.warnBg,
                              connected ? c.okText : c.warnText,
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      s.kind == 'smb'
                          ? 'SMB · ${s.host}:${s.port} / ${s.share}${s.subpath.isEmpty ? '' : '/${s.subpath}'}\n앱 내부 사본 · 다시 스캔은 사본 기준'
                          : s.uri ?? s.path,
                      style: TextStyle(fontSize: 12.5, color: c.muted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: [
                        if (s.kind == 'smb')
                          TextButton(
                            onPressed: busy
                                ? null
                                : () {
                                    setState(() {
                                      error = null;
                                      field('host').text = s.host;
                                      field('port').text = '${s.port}';
                                      field('subpath').text = s.subpath;
                                      field('name').text = s.name;
                                      field('manualShare').text = s.share;
                                      field('smbUser').clear();
                                      field('smbPassword').clear();
                                      share = s.share;
                                      shares = [];
                                      manualShare = true;
                                      smbStage = 0;
                                    });
                                  },
                            child: const Text('다시 내려받기'),
                          ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => run(() async {
                                    if (s.kind != 'smb' ||
                                        await confirmAction(
                                          context,
                                          '내려받은 사본을 삭제하고 연결을 해제할까요? 읽던 진행도는 보존됩니다.',
                                          confirmLabel: '연결 해제',
                                        )) {
                                      await a.removeLocalSource(s);
                                    }
                                  }),
                          child: const Text('연결 해제'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            Wrap(
              children: [
                button('+ 폰 폴더 연결', () async {
                  final source = await a.folders.pickFolder();
                  if (source != null) {
                    await a.local.addSource(source);
                    await a.scan();
                  }
                }),
                button('파일 / 압축 가져오기', () async {
                  final source = await a.folders.importFiles();
                  if (source != null) {
                    await a.local.addSource(source);
                    await a.scan();
                  }
                }),
                button('다시 스캔', a.scan),
                button('진행도 백업', () async {
                  final data = await a.local.backupProgress();
                  await FilePicker.saveFile(
                    dialogTitle: '진행도 백업',
                    fileName: 'kame-progress.json',
                    bytes: utf8.encode(data),
                  );
                }),
                button('진행도 복원', () async {
                  final result = await FilePicker.pickFile();
                  if (result == null) return;
                  final bytes = await result.readAsBytes();
                  await a.local.restoreProgress(utf8.decode(bytes));
                  await a.refresh();
                }),
                button('로컬 진행도 초기화', () async {
                  if (await confirmAction(context, '모든 로컬 진행도를 초기화할까요?')) {
                    await a.local
                        .resetProgress(a.books.map((b) => b.id).toList());
                    await a.refresh();
                  }
                }),
                button('웹서버 연결로 전환', a.chooseMode),
              ],
            ),
          ]),
          smbCard(),
        ] else ...[
          card('내 계정 · ${a.me['username']}', [
            SelectableText(a.serverUrl, style: TextStyle(color: c.muted)),
            const SizedBox(height: 16),
            input('current', '현재 비밀번호', secret: true),
            input('password', '새 비밀번호 · 10자 이상', secret: true),
            button('비밀번호 변경', () async {
              await call('/password', 'PUT', {
                'current': field('current').text,
                'password': field('password').text,
              });
              field('password').clear();
              await a.logout();
            }),
            const SizedBox(height: 6),
            Wrap(
              children: [
                button('모든 기기에서 로그아웃', () => a.logout(all: true)),
                button('이 기기에서 로그아웃', a.logout),
                button('로컬 서재로 전환', () async {
                  await a.logout();
                  await a.useLocal();
                }),
              ],
            ),
          ]),
          if (a.me['admin'] == true) ...[
            card('내 저장소', [
              for (final r in libraries)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: c.surface2,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: c.line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              r['name'] ?? r['path'],
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          _pill(
                            r['connected'] == true ? '● 연결됨' : '○ 연결 확인',
                            r['connected'] == true ? c.okBg : c.warnBg,
                            r['connected'] == true ? c.okText : c.warnText,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${r['path']}',
                        style: TextStyle(fontSize: 12.5, color: c.muted),
                      ),
                      if (r['smb'] != null) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          children: [
                            button('다시 내려받기', () async {
                              for (final key in ['host', 'port', 'subpath']) {
                                field(key).text = '${r['smb'][key] ?? ''}';
                              }
                              field('name').text = r['name'] ?? '';
                              field('smbUser').clear();
                              field('smbPassword').clear();
                              smbStage = 0;
                              share = null;
                              shares = [];
                            }),
                            button('연결 해제', () async {
                              await call(
                                '/smb/${r['smb']['id']}',
                                'DELETE',
                                null,
                              );
                            }),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              input('libraryName', '저장소 이름'),
              input('path', '컨테이너 내부 경로 · /library/comics'),
              Text(
                'NAS 폴더를 Docker /library 아래에 연결한 뒤 내부 경로를 등록하세요.',
                style: TextStyle(fontSize: 12.5, color: c.muted),
              ),
              const SizedBox(height: 12),
              Wrap(
                children: [
                  button('저장소 등록', () async {
                    await call('/libraries', 'POST', {
                      'name': field('libraryName').text,
                      'path': field('path').text,
                    });
                  }),
                  button('↻ 서재 스캔', a.scan),
                  button('서버 DB 백업', () async {
                    final r = await (a.repository as ServerLibraryRepository)
                        .request('/backup');
                    await FilePicker.saveFile(
                      fileName: 'kame-backup.sqlite',
                      bytes: r.bodyBytes,
                    );
                  }),
                ],
              ),
            ]),
            smbCard(),
            card('함께 읽는 사람들', [
              input('newUser', '새 아이디'),
              input('newPassword', '초기 비밀번호 · 10자 이상', secret: true),
              button('계정 만들기', () async {
                await call('/users', 'POST', {
                  'username': field('newUser').text,
                  'password': field('newPassword').text,
                });
                field('newPassword').clear();
              }),
              const SizedBox(height: 8),
              for (final u in users)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: c.soft,
                    foregroundColor: c.blue,
                    child: Text(
                      '${u['username']}'.isEmpty
                          ? '?'
                          : '${u['username']}'.substring(0, 1).toUpperCase(),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  title: Text(
                    u['username'],
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: _pill(
                        u['admin'] == true
                            ? '관리자'
                            : u['active'] == true
                                ? '사용 중'
                                : '사용 중지',
                        u['admin'] == true
                            ? c.soft
                            : u['active'] == true
                                ? c.okBg
                                : c.warnBg,
                        u['admin'] == true
                            ? c.blue
                            : u['active'] == true
                                ? c.okText
                                : c.warnText,
                      ),
                    ),
                  ),
                  trailing: u['admin'] == true
                      ? null
                      : PopupMenuButton<String>(
                          onSelected: (v) => run(() async {
                            if (v == 'active') {
                              await call('/users/${u['id']}', 'PUT', {
                                'active': u['active'] != true,
                              });
                            } else {
                              final password = await askPassword();
                              if (password != null) {
                                await call('/users/${u['id']}', 'PUT', {
                                  'password': password,
                                });
                              }
                            }
                          }),
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'password',
                              child: Text('비밀번호 재설정'),
                            ),
                            PopupMenuItem(
                              value: 'active',
                              child: Text(
                                u['active'] == true ? '사용 중지' : '활성화',
                              ),
                            ),
                          ],
                        ),
                ),
            ]),
          ],
        ],
        card('앱 정보 · 오픈소스 라이선스', [
          Text(
            'Kame 1.0.0 · MIT License',
            style: TextStyle(color: c.muted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Wrap(
            children: [
              OutlinedButton(
                onPressed: () {
                  registerKameLicenses();
                  showLicensePage(
                    context: context,
                    applicationName: 'Kame',
                    applicationVersion: '1.0.0',
                    applicationIcon: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Image.asset(
                        'assets/images/kame_logo.png',
                        width: 48,
                        height: 48,
                        fit: BoxFit.contain,
                      ),
                    ),
                    applicationLegalese: 'MIT License · Kame Contributors',
                  );
                },
                child: const Text('오픈소스 라이선스 보기'),
              ),
            ],
          ),
        ]),
      ],
    );
  }

  Future<String?> askPassword() async {
    final c = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('새 비밀번호 · 10자 이상'),
        content: TextField(controller: c, obscureText: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('저장'),
          ),
        ],
      ),
    );
    c.dispose();
    return value;
  }

  int _smbPort() {
    final p = int.tryParse(field('port').text.trim());
    if (p == null || p < 1 || p > 65535) {
      throw const FormatException('올바른 포트를 입력하세요');
    }
    return p;
  }

  Map<String, dynamic> get smb => {
        'host': field('host').text.trim(),
        'port': int.tryParse(field('port').text.trim()) ?? 445,
        'username': field('smbUser').text,
        'password': field('smbPassword').text,
        'share': share,
        'subpath': field('subpath').text,
        'name': field('name').text,
      };

  Widget smbCard() {
    final c = KameColors.of(context);
    Widget stepPill(int n, String label) {
      final done = smbStage >= n;
      final active = smbStage == n - 1;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: done
              ? c.okBg
              : active
                  ? c.soft
                  : c.bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? c.blue : c.line,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: done
                ? c.okText
                : active
                    ? c.blue
                    : c.muted,
          ),
        ),
      );
    }

    return card('SMB 저장소 연결', [
      Text(
        a.mode == LibraryMode.local
            ? '서버의 책을 이 기기 앱 내부 폴더로 내려받습니다. 원본은 변경하지 않습니다. 비밀번호는 저장하지 않으며 다시 내려받기 시 다시 입력합니다.'
            : '서버의 책을 Kame 서버 데이터 폴더로 내려받습니다. 원본은 변경하지 않습니다.',
        style: TextStyle(fontSize: 13, color: c.muted, height: 1.5),
      ),
      const SizedBox(height: 14),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          stepPill(1, '1 · 서버 확인'),
          stepPill(2, '2 · 공유폴더 조회'),
          stepPill(3, '3 · 저장소 등록'),
        ],
      ),
      const SizedBox(height: 16),
      const Text(
        '1 · 서버 확인',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 10),
      input(
        'host',
        '서버 주소',
        changed: (_) => setState(() {
          epoch++;
          smbStage = 0;
          share = null;
        }),
      ),
      input(
        'port',
        '포트',
        changed: (_) => setState(() {
          epoch++;
          smbStage = 0;
          share = null;
        }),
      ),
      button('서버 확인', () async {
        final token = ++epoch;
        final host = field('host').text.trim();
        final port = _smbPort();
        if (a.mode == LibraryMode.local) {
          await a.smb.probe(host, port);
        } else {
          await call('/smb/probe', 'POST', {...smb, 'host': host, 'port': port});
        }
        if (token == epoch) smbStage = 1;
      }),
      if (smbStage >= 1) ...[
        const Divider(height: 24),
        const Text(
          '2 · 로그인 및 공유폴더 조회 · 게스트는 비워 두세요',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        input(
          'smbUser',
          'SMB 아이디',
          changed: (_) => setState(() {
            epoch++;
            smbStage = 1;
            share = null;
          }),
        ),
        input(
          'smbPassword',
          'SMB 비밀번호',
          secret: true,
          changed: (_) => setState(() {
            epoch++;
            smbStage = 1;
            share = null;
          }),
        ),
        button('공유폴더 불러오기', () async {
          final token = ++epoch;
          final host = field('host').text.trim();
          final port = _smbPort();
          if (a.mode == LibraryMode.local) {
            shares = await a.smb.listShares(
              host: host,
              port: port,
              username: field('smbUser').text,
              password: field('smbPassword').text,
            );
          } else {
            final result = await (a.repository as ServerLibraryRepository).api(
              '/smb/shares',
              method: 'POST',
              body: {...smb, 'host': host, 'port': port},
            );
            shares = List<String>.from(result['shares']);
          }
          if (token == epoch) {
            final manual = field('manualShare').text.trim();
            share = shares.contains(manual) ? manual : null;
            manualShare = shares.isEmpty;
            smbStage = 2;
          }
        }),
      ],
      if (smbStage >= 2) ...[
        const Divider(height: 24),
        const Text(
          '3 · 공유폴더 및 저장소 등록',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        if (!manualShare && shares.isNotEmpty)
          DropdownButtonFormField<String>(
            key: ValueKey('share:$epoch:$share'),
            initialValue: share,
            hint: const Text('공유폴더를 선택하세요'),
            items: shares
                .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                .toList(),
            onChanged: (s) => setState(() {
              share = s;
              if (field('name').text.trim().isEmpty) field('name').text = s!;
            }),
          ),
        if (manualShare || shares.isEmpty) ...[
          if (shares.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('조회된 공유폴더가 없습니다. 공유폴더 이름을 직접 입력할 수 있습니다.'),
            ),
          input('manualShare', '공유폴더 직접 입력'),
        ],
        if (shares.isNotEmpty)
          TextButton(
            onPressed: () => setState(() => manualShare = !manualShare),
            child: Text(manualShare ? '공유폴더 목록에서 선택' : '공유폴더 직접 입력'),
          ),
        const SizedBox(height: 12),
        input('subpath', '하위 경로 · 선택'),
        input('name', '저장소 표시 이름'),
        button('SMB 저장소 연결', () async {
          final host = field('host').text.trim();
          final port = _smbPort();
          final selected = (manualShare || shares.isEmpty)
              ? field('manualShare').text.trim()
              : share;
          if (selected == null || selected.isEmpty) {
            throw StateError('공유폴더를 선택하세요');
          }
          if (a.mode == LibraryMode.local) {
            final source = await a.smb.connect(
              host: host,
              port: port,
              username: field('smbUser').text,
              password: field('smbPassword').text,
              share: selected,
              subpath: field('subpath').text.trim(),
              name: field('name').text.trim(),
            );
            await a.local.addSource(source);
          } else {
            await call('/smb/connect', 'POST', {
              ...smb,
              'host': host,
              'port': port,
              'share': selected,
            });
          }
          field('smbPassword').clear();
          await a.scan();
          smbStage = 0;
        }),
      ],
    ]);
  }
}
