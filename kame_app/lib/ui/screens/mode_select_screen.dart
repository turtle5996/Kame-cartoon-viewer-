import 'package:flutter/material.dart';
import '../../core/app_controller.dart';
import '../../core/models.dart';
import '../../data/repository/server_library_repository.dart';
import '../theme/kame_theme.dart';

class ModeSelectScreen extends StatefulWidget {
  final AppController controller;
  const ModeSelectScreen({super.key, required this.controller});
  @override
  State<ModeSelectScreen> createState() => _ModeSelectScreenState();
}

class _ModeSelectScreenState extends State<ModeSelectScreen> {
  late final url = TextEditingController(text: widget.controller.serverUrl);
  final username = TextEditingController(), password = TextEditingController();
  bool server = false, remember = true, busy = false, setup = false, checked = false;
  String? error;

  @override
  void dispose() {
    url.dispose();
    username.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _modeTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback? onTap,
  }) {
    final c = KameColors.of(context);
    return Material(
      color: selected ? c.soft : c.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? c.blue : c.line,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: selected ? c.blue : c.soft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  color: selected
                      ? (c.isDark ? const Color(0xFF07131E) : Colors.white)
                      : c.blue,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 12.5, color: c.muted),
                    ),
                  ],
                ),
              ),
              Icon(
                selected ? Icons.expand_less_rounded : Icons.chevron_right_rounded,
                color: selected ? c.blue : c.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KameColors.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              c.soft.withValues(alpha: c.isDark ? 0.45 : 0.72),
              c.bg,
              c.bg,
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                    side: BorderSide(color: c.line),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(26),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const KameBrand(),
                        const SizedBox(height: 20),
                        Text(
                          'YOUR QUIET READING SPACE',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.8,
                            color: c.blue,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          '모드 선택',
                          style: TextStyle(
                            fontSize: 25,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '읽던 이야기, 멈췄던 페이지에서 이어가세요.',
                          style: TextStyle(fontSize: 14, color: c.muted),
                        ),
                        const SizedBox(height: 22),
                        _modeTile(
                          icon: Icons.folder_copy_outlined,
                          title: '로컬 서재',
                          subtitle: '기기 내부 폴더 · 로그인 없이 오프라인',
                          selected: false,
                          onTap: busy ? null : () => run(widget.controller.useLocal),
                        ),
                        const SizedBox(height: 12),
                        _modeTile(
                          icon: Icons.cloud_outlined,
                          title: 'Kame 웹서버 연결',
                          subtitle: '내 NAS·도커 서버와 진행도 동기화',
                          selected: server,
                          onTap: busy ? null : () => setState(() => server = !server),
                        ),
                        if (server) ...[
                          const SizedBox(height: 18),
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: c.surface2,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: c.line),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: checked ? c.okBg : c.soft,
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        checked ? '2 · 계정 로그인' : '1 · 서버 주소 확인',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: checked ? c.okText : c.blue,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                TextField(
                                  controller: url,
                                  decoration: const InputDecoration(
                                    labelText: '서버 URL',
                                    hintText: 'http://192.168.0.10:9080',
                                    prefixIcon: Icon(Icons.link_rounded),
                                  ),
                                  keyboardType: TextInputType.url,
                                  onChanged: (_) => setState(() => checked = false),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton(
                                  onPressed: busy
                                      ? null
                                      : () => run(() async {
                                            final normalized = SavedServer.normalize(url.text);
                                            await widget.controller.local.setValue(
                                              'serverUrl',
                                              normalized,
                                            );
                                            widget.controller.serverUrl = normalized;
                                            final repo = ServerLibraryRepository(normalized);
                                            final status = await repo.api('/status');
                                            repo.client.close();
                                            if (mounted) {
                                              setState(() {
                                                setup = status['setup_required'] == true;
                                                checked = true;
                                              });
                                            }
                                          }),
                                  child: const Text('서버 확인'),
                                ),
                                if (checked) ...[
                                  const SizedBox(height: 16),
                                  const Divider(height: 1),
                                  const SizedBox(height: 14),
                                  Text(
                                    setup
                                        ? '나만의 서재를 시작하세요 · 최초 관리자 생성'
                                        : '다시 만나서 반가워요',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  TextField(
                                    controller: username,
                                    decoration: const InputDecoration(
                                      labelText: '아이디',
                                      prefixIcon: Icon(Icons.person_outline_rounded),
                                    ),
                                    autofillHints: const [AutofillHints.username],
                                  ),
                                  const SizedBox(height: 12),
                                  TextField(
                                    controller: password,
                                    obscureText: true,
                                    decoration: InputDecoration(
                                      labelText: setup ? '비밀번호 · 10자 이상' : '비밀번호',
                                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                                    ),
                                    autofillHints: const [AutofillHints.password],
                                  ),
                                  const SizedBox(height: 4),
                                  CheckboxListTile(
                                    contentPadding: EdgeInsets.zero,
                                    value: remember,
                                    onChanged: (v) => setState(() => remember = v!),
                                    title: const Text(
                                      '로그인 유지 · 30일',
                                      style: TextStyle(fontSize: 13.5),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  FilledButton(
                                    onPressed: busy
                                        ? null
                                        : () => run(() async {
                                              final repo = widget.controller.server(
                                                url.text,
                                                remember,
                                              );
                                              await repo.login(
                                                username.text.trim(),
                                                password.text,
                                                remember,
                                                setup: setup,
                                              );
                                              await widget.controller.useServer(repo);
                                            }),
                                    child: Text(setup ? '관리자 계정 만들기' : '로그인'),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        if (busy)
                          const Padding(
                            padding: EdgeInsets.only(top: 18),
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        if (error != null) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.error.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: theme.colorScheme.error.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              error!,
                              style: TextStyle(
                                color: theme.colorScheme.error,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
