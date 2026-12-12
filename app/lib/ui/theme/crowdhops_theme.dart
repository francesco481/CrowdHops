import 'package:flutter/material.dart';

/// Design tokens. A neutral, slightly cool dark base with one accent colour;
/// semantic colours (mint / red / amber / gold / verified) are reserved for
/// status, never decoration.
class CrowdHopsColors {
  // Landing-page palette (landing/index.html :root). Night tones for the app
  // base, flare pink as the one accent, sky blue as the second.
  static const deep = Color(0xFF0A0612);
  static const night = Color(0xFF140C22);
  static const ground = Color(0xFF22143D);
  static const field = Color(0xFF2A1A4A);
  static const line = Color(0xFF7A63B0);
  static const soft = Color(0xFFD3C8EA);
  static const ink = Color(0xFF0C0A10);
  static const cream = Color(0xFFF7EDE2);
  static const shade = Color(0xFFEAD6C2);
  static const flare = Color(0xFFFFA0D1);
  static const flareDark = Color(0xFFE57FB6);
  static const flareHot = Color(0xFFE0218A);
  static const sky = Color(0xFFA5DCFF);

  // App roles
  static const bg = deep;
  static const surface = night;
  static const surface2 = Color(0xFF1E1430);
  static const border = Color(0x1FFFFFFF);
  static const text = Color(0xFFFFFFFF);
  static const muted = Color(0xFFA79DBD);

  static const accent = flare;
  static const accentDeep = flareDark;
  static const onAccent = ink;
  static const accentSoft = Color(0x29FFA0D1);

  // Semantic
  static const amber = Color(0xFFFFC48A);
  static const mint = Color(0xFF7FE3C0);
  static const red = Color(0xFFFF5468);
  static const verified = sky;
  static const gold = Color(0xFFFFD98A);

  /// Kept for screens not redesigned yet: a near-flat pink sweep.
  static const igGradient = LinearGradient(
    colors: [flare, flareDark],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const dmGradient = igGradient;
}

ThemeData buildCrowdHopsTheme() {
  const radius = 14.0;
  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(radius),
  );
  const pill = StadiumBorder();
  const buttonText = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.1,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: 'InterTight',
  );

  return base.copyWith(
    scaffoldBackgroundColor: CrowdHopsColors.bg,
    splashFactory: InkSparkle.splashFactory,
    colorScheme: const ColorScheme.dark(
      surface: CrowdHopsColors.surface,
      surfaceContainerHighest: CrowdHopsColors.surface2,
      primary: CrowdHopsColors.accent,
      onPrimary: CrowdHopsColors.onAccent,
      primaryContainer: CrowdHopsColors.accentSoft,
      onPrimaryContainer: CrowdHopsColors.text,
      secondary: CrowdHopsColors.sky,
      onSecondary: CrowdHopsColors.ink,
      error: CrowdHopsColors.red,
      onSurface: CrowdHopsColors.text,
      onSurfaceVariant: CrowdHopsColors.muted,
      outline: CrowdHopsColors.border,
      outlineVariant: CrowdHopsColors.border,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: CrowdHopsColors.text,
      displayColor: CrowdHopsColors.text,
    ),
    dividerTheme: const DividerThemeData(
      color: CrowdHopsColors.border,
      thickness: 1,
      space: 1,
    ),
    cardTheme: CardThemeData(
      color: CrowdHopsColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: CrowdHopsColors.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: CrowdHopsColors.surface2,
      labelStyle: const TextStyle(color: CrowdHopsColors.muted),
      floatingLabelStyle: const TextStyle(color: CrowdHopsColors.flare),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radius),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radius),
        borderSide: const BorderSide(color: CrowdHopsColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radius),
        borderSide:
            const BorderSide(color: CrowdHopsColors.accent, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: CrowdHopsColors.accent,
        foregroundColor: CrowdHopsColors.onAccent,
        minimumSize: const Size(64, 48),
        shape: pill,
        textStyle: buttonText,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: CrowdHopsColors.accent,
        foregroundColor: CrowdHopsColors.onAccent,
        elevation: 0,
        shape: pill,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: CrowdHopsColors.text,
        side: const BorderSide(color: CrowdHopsColors.border),
        shape: pill,
        textStyle: buttonText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: CrowdHopsColors.accent,
        textStyle: buttonText,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? CrowdHopsColors.ink : CrowdHopsColors.muted),
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected)
              ? CrowdHopsColors.accent
              : CrowdHopsColors.surface2),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: CrowdHopsColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: CrowdHopsColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: CrowdHopsColors.border),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      actionTextColor: CrowdHopsColors.flare,
      behavior: SnackBarBehavior.floating,
      backgroundColor: CrowdHopsColors.surface2,
      contentTextStyle: const TextStyle(color: CrowdHopsColors.text),
      shape: rounded,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: CrowdHopsColors.bg,
      surfaceTintColor: Colors.transparent,
      indicatorColor: CrowdHopsColors.accentSoft,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          color: selected ? CrowdHopsColors.accent : CrowdHopsColors.muted,
          size: 23,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? CrowdHopsColors.text : CrowdHopsColors.muted,
        );
      }),
    ),
  );
}
