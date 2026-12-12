import 'package:flutter/material.dart';

class CrowdHopsColors {
  static const bg = Color(0xFF000000);
  static const surface = Color(0xFF0B0E13);
  static const surface2 = Color(0xFF121720);
  static const border = Color(0xFF1E2633);
  static const text = Color(0xFFF3F6FA);
  static const muted = Color(0xFF8B98A9);
  static const neon = Color(0xFF00F5D4);
  static const pink = Color(0xFFFF2A85);
  static const amber = Color(0xFFFFB703);
  static const red = Color(0xFFFF2E4C);
  static const green = Color(0xFF2EE59D);
}

ThemeData buildCrowdHopsTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: CrowdHopsColors.bg,
    colorScheme: const ColorScheme.dark(
      surface: CrowdHopsColors.surface,
      primary: CrowdHopsColors.neon,
      secondary: CrowdHopsColors.pink,
      error: CrowdHopsColors.red,
      onPrimary: Color(0xFF001012),
      onSurface: CrowdHopsColors.text,
    ),
    cardTheme: CardThemeData(
      color: CrowdHopsColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: CrowdHopsColors.border),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: CrowdHopsColors.surface,
      indicatorColor: CrowdHopsColors.neon.withValues(alpha: 0.14),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: selected ? CrowdHopsColors.neon : CrowdHopsColors.muted,
        );
      }),
    ),
  );
}
