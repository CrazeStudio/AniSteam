import 'package:flutter/material.dart';

/// Obsidian OLED + Electric Sakura cinema theme.
class AppTheme {
  const AppTheme._();

  static const Color bg = Color(0xFF060608);
  static const Color surface = Color(0xFF0F1016);
  static const Color surfaceHigh = Color(0xFF171822);
  static const Color surfaceGlass = Color(0xCC12131C);
  static const Color border = Color(0xFF262838);

  static const Color primary = Color(0xFFFF3B6B);
  static const Color primarySoft = Color(0xFFFF6B8E);
  static const Color accent = Color(0xFFFFB347);
  static const Color textPrimary = Color(0xFFF4F5FA);
  static const Color textSecondary = Color(0xFF8F95AD);
  static const Color success = Color(0xFF2BD999);
  static const Color danger = Color(0xFFFF4D6D);

  static const LinearGradient primaryGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFF2E63), Color(0xFFFF6B4A)],
  );

  static ThemeData get darkTheme {
    const scheme = ColorScheme.dark(
      primary: primary,
      secondary: accent,
      surface: surface,
      onPrimary: Colors.white,
      onSecondary: Color(0xFF1B1200),
      onSurface: textPrimary,
      error: danger,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: border, width: 0.7),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 22,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surfaceHigh,
        selectedColor: primary.withValues(alpha: 0.2),
        labelStyle: const TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600),
        side: const BorderSide(color: border, width: 0.7),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceHigh,
        hintStyle: const TextStyle(color: textSecondary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: border, width: 0.8),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: border, width: 0.8),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: primary, width: 1.4),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceHigh,
        contentTextStyle: const TextStyle(color: textPrimary),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}
