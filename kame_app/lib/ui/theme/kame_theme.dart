import 'package:flutter/material.dart';

class KameColors extends ThemeExtension<KameColors> {
  final Color bg, surface, text, muted, line, blue, soft;
  const KameColors(
    this.bg,
    this.surface,
    this.text,
    this.muted,
    this.line,
    this.blue,
    this.soft,
  );

  static const light = KameColors(
    Color(0xFFF1F5F9),
    Color(0xFFFFFFFF),
    Color(0xFF132A40),
    Color(0xFF5F778D),
    Color(0xFFD6E2ED),
    Color(0xFF1577BE),
    Color(0xFFE4F1FA),
  );

  static const dark = KameColors(
    Color(0xFF0B1622),
    Color(0xFF132334),
    Color(0xFFE2EFF8),
    Color(0xFF8FA8BE),
    Color(0xFF243B50),
    Color(0xFF56B4EE),
    Color(0xFF1B364D),
  );

  bool get isDark => bg.computeLuminance() < 0.2;
  Color get surface2 => isDark ? const Color(0xFF172B40) : const Color(0xFFF8FBFE);
  Color get okBg => isDark ? const Color(0xFF143628) : const Color(0xFFE7F6EE);
  Color get okText => isDark ? const Color(0xFF65D6A3) : const Color(0xFF137A4B);
  Color get warnBg => isDark ? const Color(0xFF3B2D18) : const Color(0xFFFFF4E5);
  Color get warnText => isDark ? const Color(0xFFF3BD6B) : const Color(0xFF9A5B13);

  @override
  KameColors copyWith() => this;

  @override
  KameColors lerp(covariant KameColors? other, double t) =>
      t < .5 ? this : other ?? this;

  static KameColors of(BuildContext c) =>
      Theme.of(c).extension<KameColors>() ??
      (Theme.of(c).brightness == Brightness.dark ? dark : light);
}

ThemeData kameTheme(bool dark) {
  final c = dark ? KameColors.dark : KameColors.light;
  final scheme = ColorScheme.fromSeed(
    seedColor: c.blue,
    brightness: dark ? Brightness.dark : Brightness.light,
  ).copyWith(
    primary: c.blue,
    onPrimary: dark ? const Color(0xFF07131E) : Colors.white,
    surface: c.surface,
    onSurface: c.text,
    outline: c.line,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    extensions: [c],
    textTheme: ThemeData(
      brightness: dark ? Brightness.dark : Brightness.light,
    ).textTheme.apply(bodyColor: c.text, displayColor: c.text),
    cardTheme: CardThemeData(
      color: c.surface,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 18),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: c.line),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surface2,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: c.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: c.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: c.blue, width: 1.8),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.text,
        backgroundColor: c.surface,
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: BorderSide(color: c.line),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF102539),
      contentTextStyle: const TextStyle(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    dividerColor: c.line,
  );
}

class KameBrand extends StatelessWidget {
  const KameBrand({super.key});
  @override
  Widget build(BuildContext context) {
    final c = KameColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 36,
          height: 36,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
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
                  : c.blue.withValues(alpha: 0.22),
            ),
            boxShadow: [
              BoxShadow(
                color: c.isDark
                    ? Colors.black.withValues(alpha: 0.32)
                    : c.blue.withValues(alpha: 0.16),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Image.asset(
            'assets/images/kame_logo.png',
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          'Kame',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.9,
          ),
        ),
      ],
    );
  }
}
