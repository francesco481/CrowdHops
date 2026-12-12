import 'package:flutter/material.dart';

class CrowdHopsColors {
  static const bg = Color(0xFF000000);
  static const surface = Color(0xFF121216);
  static const surface2 = Color(0xFF1C1C24);
  static const border = Color(0x14FFFFFF);
  static const text = Color(0xFFFFFFFF);
  static const muted = Color(0xFF9898A6);
  static const sunsetOrange = Color(0xFFFF7A00);
  static const instaRose = Color(0xFFFF0069);
  static const electricViolet = Color(0xFF7638FA);
  static const mint = Color(0xFF00E5A3);
  static const red = Color(0xFFFF2B4E);
  static const verified = Color(0xFF38BDF8);
  static const gold = Color(0xFFFBBF24);

  static const igGradient = LinearGradient(
    colors: [sunsetOrange, instaRose, electricViolet],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const dmGradient = LinearGradient(
    colors: [electricViolet, instaRose],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

ThemeData buildCrowdHopsTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: CrowdHopsColors.bg,
    colorScheme: const ColorScheme.dark(
      surface: CrowdHopsColors.surface,
      primary: CrowdHopsColors.instaRose,
      secondary: CrowdHopsColors.electricViolet,
      error: CrowdHopsColors.red,
      onPrimary: Colors.white,
      onSurface: CrowdHopsColors.text,
    ),
    cardTheme: CardThemeData(
      color: CrowdHopsColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: CrowdHopsColors.bg,
      indicatorColor: CrowdHopsColors.surface2,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          color: selected ? CrowdHopsColors.text : CrowdHopsColors.muted,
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
