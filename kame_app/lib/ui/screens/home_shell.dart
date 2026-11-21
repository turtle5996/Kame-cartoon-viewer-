import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../core/app_controller.dart';
import '../../core/models.dart';
import '../../core/navigation.dart';
import '../../data/platform/orientation_lock.dart';
import '../theme/kame_theme.dart';
import 'settings_screen.dart';
import 'reader_screen.dart';

Future<void> reportAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }
}

Future<bool> confirmAction(
  BuildContext context,
  String text, {
  String confirmLabel = '초기화',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    ) ??
    false;

class BookCover extends StatefulWidget {
  final AppController controller;
  final Book book;
  const BookCover({super.key, required this.controller, required this.book});
  @override
  State<BookCover> createState() => _BookCoverState();
}

class _BookCoverState extends State<BookCover> {
  late Future<Uint8List?> bytes = load();
  Future<Uint8List?> load() => widget.controller.loadCover(widget.book);

  @override
  void didUpdateWidget(covariant BookCover old) {
    super.didUpdateWidget(old);
    if (old.book.id != widget.book.id ||
        old.controller.repository != widget.controller.repository) {
      bytes = load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KameColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c.soft, c.surface2],
        ),
      ),
      child: FutureBuilder<Uint8List?>(
        future: bytes,
        builder: (ctx, s) => s.data != null
            ? Image.memory(
                s.data!,
                fit: BoxFit.cover,
                errorBuilder: (_, e, st) => Center(
                  child: Icon(Icons.menu_book_rounded, size: 36, color: c.muted),
                ),
              )
            : Center(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text(
                    widget.book.title,
                    textAlign: TextAlign.center,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.muted,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  final AppController controller;
  const HomeShell({super.key, required this.controller});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int view = 0;
  String query = '';
  List<String> folder = [];
  bool scanning = false;
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(applyAppOrientation(a.settings.orientationLock));
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  AppController get a => widget.controller;

  static const tabs = ['▦ 전체 서재', '◷ 읽는 중', '✓ 완독', '⚙ 설정'];
  static const tabLabels = ['전체 서재', '읽는 중', '완독', '설정'];
  static const tabIcons = [
    Icons.grid_view_rounded,
    Icons.auto_stories_rounded,
    Icons.check_circle_outline_rounded,
    Icons.settings_rounded,
  ];

  Future<void> scan() async {
    setState(() => scanning = true);
    await reportAction(context, a.scan);
    if (mounted) setState(() => scanning = false);
  }

  Future<void> open(Book book) async {
    if (!book.available) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('저장소 연결을 확인해 주세요')),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ReaderScreen(controller: a, book: book)),
    );
    if (mounted) await reportAction(context, a.refresh);
  }

  Widget navButton(int i) {
    final c = KameColors.of(context);
    final selected = view == i;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? c.soft : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? c.blue.withValues(alpha: 0.25) : Colors.transparent,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() {
            view = i;
            folder = [];
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Icon(tabIcons[i], size: 19, color: selected ? c.blue : c.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tabLabels[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? c.blue : c.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget modeChip() {
    final c = KameColors.of(context);
    final label = a.mode == LibraryMode.local
        ? '로컬 서재 ⇄'
        : '웹서버 · ${a.me['username']} ⇄';
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: a.chooseMode,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: c.line),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: c.blue,
          ),
        ),
      ),
    );
  }

  Widget mobileBottomBar() {
    final c = KameColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: List.generate(4, (i) {
              final selected = view == i;
              return Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => setState(() {
                    view = i;
                    folder = [];
                  }),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    decoration: BoxDecoration(
                      color: selected ? c.soft : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          tabIcons[i],
                          size: 21,
                          color: selected ? c.blue : c.muted,
                        ),
                        const SizedBox(height: 3),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            tabLabels[i],
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                              color: selected ? c.blue : c.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KameColors.of(context);
    return LayoutBuilder(
      builder: (context, size) {
        final wide = size.maxWidth >= 800;
        return Scaffold(
          bottomNavigationBar: wide ? null : mobileBottomBar(),
          body: SafeArea(
            bottom: wide,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
            if (wide)
              Container(
                width: 236,
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border(right: BorderSide(color: c.line)),
                ),
                padding: const EdgeInsets.fromLTRB(18, 28, 18, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: KameBrand(),
                    ),
                    const SizedBox(height: 28),
                    for (var i = 0; i < 4; i++) navButton(i),
                    const Spacer(),
                    Text(
                      '잔잔한 파도처럼,\n이야기 속으로.',
                      style: TextStyle(fontSize: 12, color: c.muted, height: 1.5),
                    ),
                    const SizedBox(height: 12),
                    modeChip(),
                    if (a.mode == LibraryMode.server) ...[
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: () => reportAction(context, a.logout),
                        icon: const Icon(Icons.logout_rounded, size: 17),
                        label: const Text('로그아웃'),
                      ),
                    ],
                  ],
                ),
              ),
            Expanded(
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      wide ? 36 : 16,
                      14,
                      wide ? 36 : 16,
                      10,
                    ),
                    child: Column(
                      children: [
                        if (!wide) ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const KameBrand(),
                              const SizedBox(width: 8),
                              Flexible(child: modeChip()),
                            ],
                          ),
                          const SizedBox(height: 10),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _searchController,
                                decoration: InputDecoration(
                                  hintText: '서재에서 작품 찾기',
                                  prefixIcon: const Icon(Icons.search_rounded),
                                  isDense: true,
                                  filled: true,
                                  fillColor: c.surface,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 11,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(999),
                                    borderSide: BorderSide(color: c.line),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(999),
                                    borderSide: BorderSide(color: c.line),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(999),
                                    borderSide: BorderSide(color: c.blue, width: 1.6),
                                  ),
                                ),
                                onChanged: (v) => setState(() => query = v),
                              ),
                            ),
                            const SizedBox(width: 10),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                              ),
                              onPressed: () => reportAction(context, () async {
                                a.settings.theme =
                                    a.settings.theme == 'dark' ? 'light' : 'dark';
                                await a.saveSettings();
                              }),
                              child: Text(
                                a.settings.theme == 'dark' ? '☼ 라이트' : '☾ 다크',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: view == 3
                        ? SettingsScreen(controller: a)
                        : RefreshIndicator(
                            onRefresh: scan,
                            child: library(wide),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
      },
    );
  }

  Widget _statusPill(Book b) {
    final c = KameColors.of(context);
    final Color bg;
    final Color fg;
    final String label;
    if (!b.available) {
      bg = c.warnBg;
      fg = c.warnText;
      label = '연결 확인';
    } else if (b.finished) {
      bg = c.okBg;
      fg = c.okText;
      label = '완독';
    } else if (b.fraction > 0) {
      bg = c.soft;
      fg = c.blue;
      label = '${(b.fraction * 100).round()}% 읽음';
    } else {
      bg = c.bg;
      fg = c.muted;
      label = '미열람';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg),
      ),
    );
  }

  Widget library(bool wide) {
    final c = KameColors.of(context);
    List<Book> rows;
    List<Book> scoped;
    final groups = <String, List<Book>>{};
    var finishedFolders = <FinishedFolderGroup>[];

    if (view == 2) {
      final finished = computeFinishedView(a.books, query);
      finishedFolders = finished.folders;
      rows = finished.rootBooks;
      scoped = List<Book>.from(rows);
    } else {
      rows = a.books
          .where(
            (b) =>
                [...b.folder, b.title]
                    .join('/')
                    .toLowerCase()
                    .contains(query.toLowerCase()) &&
                (view != 1 || (!b.finished && b.fraction > 0)),
          )
          .where(
            (b) => folder.asMap().entries.every(
              (e) => b.folder.length > e.key && b.folder[e.key] == e.value,
            ),
          )
          .toList()
        ..sort((a, b) => compareKoreanNatural(a.title, b.title));
      if (view == 1) rows.sort((a, b) => b.updated.compareTo(a.updated));
      scoped = List<Book>.from(rows);
      if (query.isEmpty && view == 0) {
        for (final b in rows) {
          if (b.folder.length > folder.length) {
            groups.putIfAbsent(b.folder[folder.length], () => []).add(b);
          }
        }
        rows = rows.where((b) => b.folder.length == folder.length).toList();
      }
    }

    final chapter =
        folder.isNotEmpty && groups.isEmpty && query.isEmpty && view == 0;
    final recent = scoped.where((b) => b.updated > 0).toList()
      ..sort((a, b) => b.updated.compareTo(a.updated));
    final folderCount = view == 2 ? finishedFolders.length : groups.length;
    final countLabel = folderCount > 0
        ? '$folderCount개 폴더${rows.isNotEmpty ? ' · ${rows.length}${chapter ? '개 화' : '개 파일'}' : ''}'
        : '${rows.length}${chapter ? '개 화' : '개 파일'}';
    final isEmpty = view == 2
        ? (finishedFolders.isEmpty && rows.isEmpty)
        : (groups.isEmpty && rows.isEmpty);

    return ListView(
      padding: EdgeInsets.all(wide ? 36 : 16),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        if (view == 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 4,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ActionChip(
                  label: const Text('내 서재'),
                  onPressed: () => setState(() => folder = []),
                  side: BorderSide(color: c.line),
                  backgroundColor: c.surface,
                  shape: const StadiumBorder(),
                ),
                for (var i = 0; i < folder.length; i++) ...[
                  Text('›', style: TextStyle(color: c.muted)),
                  ActionChip(
                    label: Text(folder[i]),
                    onPressed: () {
                      final count = i + 1;
                      setState(() => folder = folder.take(count).toList());
                    },
                    side: BorderSide(color: c.line),
                    backgroundColor: c.surface,
                    shape: const StadiumBorder(),
                  ),
                ],
              ],
            ),
          ),
        Wrap(
          spacing: 14,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (chapter && rows.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 58,
                  height: 78,
                  child: BookCover(controller: a, book: rows.first),
                ),
              ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  folder.isEmpty ? tabs[view].substring(2) : folder.last,
                  style: const TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  countLabel,
                  style: TextStyle(fontSize: 13, color: c.muted),
                ),
              ],
            ),
            if (a.mode == LibraryMode.local || a.me['admin'] == true)
              OutlinedButton(
                style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
                onPressed: scanning ? null : scan,
                child: Text(scanning ? '스캔 중…' : '↻ 서재 스캔'),
              ),
            if (chapter && recent.isNotEmpty)
              OutlinedButton(
                style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
                onPressed: () => reset(scoped),
                child: const Text('읽던 기록 초기화'),
              ),
          ],
        ),
        const SizedBox(height: 20),
        if (chapter && recent.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 22),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [c.soft, c.surface],
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: c.blue.withValues(alpha: 0.28)),
            ),
            child: Wrap(
              spacing: 16,
              runSpacing: 14,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 48,
                        height: 66,
                        child: BookCover(controller: a, book: recent.first),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '이어서 읽기',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: c.blue,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            recent.first.title,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${status(recent.first)} · 저장된 위치에서 계속',
                            style: TextStyle(fontSize: 12.5, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                FilledButton(
                  style: FilledButton.styleFrom(shape: const StadiumBorder()),
                  onPressed: () => open(recent.first),
                  child: const Text('보던 화 바로 읽기 ›'),
                ),
              ],
            ),
          ),
        if (view == 2 && finishedFolders.isNotEmpty) ...[
          grid(
            finishedFolders,
            (g) => tile(
              g.name,
              g.coverBook,
              '완독 · ${g.books.length}',
              '${g.parentLabel != null ? '${g.parentLabel} · ' : ''}${g.books.length}개 파일 · 100% 완독',
              () => setState(() {
                view = 0;
                folder = [...g.folder];
                query = '';
                _searchController.clear();
              }),
              isFolder: true,
              barFraction: 1.0,
            ),
          ),
          if (rows.isNotEmpty) const SizedBox(height: 22),
        ],
        if (groups.isNotEmpty) ...[
          grid(
            groups.keys.toList()..sort(compareKoreanNatural),
            (name) => tile(
              name,
              groups[name]!.first,
              '폴더 · ${groups[name]!.length}',
              '${groups[name]!.length}개 파일 · 열기',
              () => setState(() => folder = [...folder, name]),
              isFolder: true,
            ),
          ),
          if (rows.isNotEmpty) const SizedBox(height: 22),
        ],
        if (chapter)
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: rows.asMap().entries.map((entry) {
                final b = entry.value;
                final isLast = recent.isNotEmpty && recent.first.id == b.id;
                return Container(
                  decoration: BoxDecoration(
                    color: isLast ? c.soft.withValues(alpha: 0.45) : null,
                    border: entry.key < rows.length - 1
                        ? Border(bottom: BorderSide(color: c.line))
                        : null,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () => open(b),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 28,
                                  child: Text(
                                    '${entry.key + 1}'.padLeft(2, '0'),
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: c.muted,
                                    ),
                                  ),
                                ),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(7),
                                  child: SizedBox(
                                    width: 44,
                                    height: 60,
                                    child: BookCover(controller: a, book: b),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        b.title,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14.5,
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          _statusPill(b),
                                          if (isLast)
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 3,
                                              ),
                                              decoration: BoxDecoration(
                                                color: c.soft,
                                                borderRadius: BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                '최근 읽은 화',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: c.blue,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (b.fraction > 0) ...[
                                        const SizedBox(height: 6),
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(999),
                                          child: LinearProgressIndicator(
                                            value: b.fraction,
                                            minHeight: 3.5,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Text(
                                  '›',
                                  style: TextStyle(fontSize: 20, color: c.muted),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (b.updated > 0)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: TextButton(
                            onPressed: () => reset([b]),
                            child: const Text('초기화'),
                          ),
                        ),
                    ],
                  ),
                );
              }).toList(),
            ),
          )
        else if (rows.isNotEmpty)
          grid(
            rows,
            (b) => tile(
              b.title,
              b,
              b.kind == 'archive'
                  ? 'CBZ / ZIP'
                  : b.kind == 'folder'
                      ? '이미지'
                      : b.kind.toUpperCase(),
              status(b),
              () => open(b),
            ),
          ),
        if (isEmpty)
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(36),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: c.line),
            ),
            child: Column(
              children: [
                Container(
                  width: 72,
                  height: 54,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: c.isDark
                          ? const [Color(0xFFF5FAFE), Color(0xFFDCECFB)]
                          : const [Color(0xFFFFFFFF), Color(0xFFE8F3FC)],
                    ),
                    border: Border.all(
                      color: c.isDark
                          ? const Color(0x73B9DEFA)
                          : c.blue.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Image.asset(
                    'assets/images/kame_logo.png',
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  '표시할 작품이 없습니다',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  '설정에서 폰 폴더를 연결하거나 파일을 가져오세요.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c.muted),
                ),
              ],
            ),
          ),
      ],
    );
  }

  String status(Book b) => !b.available
      ? '연결 확인'
      : b.finished
          ? '완독'
          : b.fraction > 0
              ? '${(b.fraction * 100).round()}% 읽음'
              : '미열람';

  Future<void> reset(List<Book> books) async {
    if (await confirmAction(context, '읽던 기록을 초기화할까요?')) {
      if (!mounted) return;
      await reportAction(context, () async {
        await a.repository!.resetProgress(books.map((b) => b.id).toList());
        await a.refresh();
      });
    }
  }

  Widget grid<T>(List<T> rows, Widget Function(T) builder) => LayoutBuilder(
        builder: (context, s) {
          final count = (s.maxWidth / 155).floor().clamp(2, 8);
          final scale = MediaQuery.textScalerOf(context).scale(1);
          const spacing = 16.0;
          final tileWidth = (s.maxWidth - spacing * (count - 1)) / count;
          final tileHeight = tileWidth * (4.15 / 3.0) + 18.0 + 44.0 * scale;
          return GridView.count(
            crossAxisCount: count,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: spacing,
            mainAxisSpacing: 20,
            childAspectRatio: (tileWidth / tileHeight).clamp(0.35, 0.72),
            children: rows.map(builder).toList(),
          );
        },
      );

  Widget tile(
    String title,
    Book book,
    String badge,
    String subtitle,
    VoidCallback tap, {
    bool isFolder = false,
    double? barFraction,
  }) {
    final c = KameColors.of(context);
    final progressValue =
        barFraction ?? (!isFolder && book.fraction > 0 ? book.fraction : null);
    final coverCard = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: c.line),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          fit: StackFit.expand,
          children: [
            BookCover(controller: a, book: book),
            Positioned(
              left: 8,
              top: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xBF0B1928),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                  ),
                ),
                child: Text(
                  badge,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            if (progressValue != null && progressValue > 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(
                  value: progressValue,
                  minHeight: 4,
                  backgroundColor: Colors.black.withValues(alpha: 0.25),
                ),
              ),
          ],
        ),
      ),
    );

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: tap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 3 / 4.15,
            child: isFolder
                ? Stack(
                    children: [
                      Positioned(
                        top: 0,
                        left: 12,
                        right: 12,
                        height: 16,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: c.soft,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: c.line),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 3,
                        left: 6,
                        right: 6,
                        height: 16,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: c.surface2,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: c.line),
                          ),
                        ),
                      ),
                      Positioned.fill(top: 6, child: coverCard),
                    ],
                  )
                : coverCard,
          ),
          const SizedBox(height: 8),
          Text(
            '${isFolder ? '◫ ' : ''}$title',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: c.muted),
          ),
        ],
      ),
    );
  }
}
