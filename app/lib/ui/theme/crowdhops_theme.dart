import 'package:flutter/material.dart';

class CrowdHopsColors {
  static const bg = Color(0xFF09090B);
  static const surface = Color(0xFF131317);
  static const surface2 = Color(0xFF1C1C22);
  static const border = Color(0x14FFFFFF);
  static const text = Color(0xFFFAFAFA);
  static const muted = Color(0xFF9CA3AF);
  static const bpCoral = Color(0xFFFF5A36);
  static const bpGold = Color(0xFFFBBF24);
  static const mint = Color(0xFF34D399);
  static const red = Color(0xFFEF4444);
  static const verified = Color(0xFF38BDF8);
}

ThemeData buildCrowdHopsTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: CrowdHopsColors.bg,
    colorScheme: const ColorScheme.dark(
      surface: CrowdHopsColors.surface,
      primary: CrowdHopsColors.bpCoral,
      secondary: CrowdHopsColors.verified,
      error: CrowdHopsColors.red,
      onPrimary: Colors.white,
      onSurface: CrowdHopsColors.text,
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
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: CrowdHopsColors.surface,
      indicatorColor: const Color(0x0FFFFFFF),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: selected ? CrowdHopsColors.text : CrowdHopsColors.muted,
        );
      }),
    ),
  );
}
