import 'package:flutter/material.dart';

class AppTheme {
  static const Color primaryGrey = Color(0xFF303030);
  static const Color secondaryGrey = Color(0xFF424242);
  static const Color accentBlue = Color(0xFF3F51B5);
  static const Color accentPurple = Color(0xFF673AB7);
  static const Color accentRed = Color(0xFFE53935);

  static ThemeData darkTheme = ThemeData.dark().copyWith(
    scaffoldBackgroundColor: primaryGrey,
    primaryColor: primaryGrey,
    appBarTheme: const AppBarTheme(
      backgroundColor: primaryGrey,
      elevation: 0,
    ),
    bottomNavigationBarTheme: const BottomNavigationBarThemeData(
      backgroundColor: secondaryGrey,
      selectedItemColor: accentBlue,
      unselectedItemColor: Colors.grey,
    ),
    cardTheme: const CardThemeData(
      color: secondaryGrey,
      elevation: 2,
    ),
    colorScheme: const ColorScheme.dark(
      primary: accentBlue,
      secondary: accentPurple,
      error: accentRed,
      surface: secondaryGrey,
    ),
  );
}