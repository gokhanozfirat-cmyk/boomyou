import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

// Web (diger.edgebrief.com) uses a calm light palette: soft off-white,
// dark-gray text, muted blue-gray accent instead of neon red. Mobile keeps
// the original dark theme. kIsWeb is a compile-time const, so these stay const.
const Color kBackground = kIsWeb ? Color(0xFFF2F1ED) : Color(0xFF0A0A0F);
const Color kAccentRed = kIsWeb ? Color(0xFF6E8CAB) : Color(0xFFFF3B3B);
const Color kAccentGreen = kIsWeb ? Color(0xFF6F9E84) : Color(0xFF00FF87);
const Color kBombBody = kIsWeb ? Color(0xFFFAF9F6) : Color(0xFF1A1A2E);
const Color kBombBorder = kIsWeb ? Color(0xFFDAD7CF) : Color(0xFF2A2A4E);
const Color kTextPrimary = kIsWeb ? Color(0xFF2A2A2E) : Color(0xFFFFFFFF);
const Color kTextSecondary = kIsWeb ? Color(0xFF7A7A82) : Color(0xFF8A8A9A);
const Color kHeartActive = Color(0xFFFF3B3B);
const Color kHeartInactive = Color(0xFF3A2A2A);
const Color kButtonBg = kIsWeb ? Color(0xFFE6E4DE) : Color(0xFF1E1E30);
const Color kInputBg = kIsWeb ? Color(0xFFFBFAF8) : Color(0xFF12121E);
// Background of the user's own chat bubbles.
const Color kMyBubble = kIsWeb ? Color(0xFFDCE4EC) : Color(0xC8FF3B3B);

ThemeData buildAppTheme() {
  return ThemeData(
    brightness: kIsWeb ? Brightness.light : Brightness.dark,
    scaffoldBackgroundColor: kBackground,
    colorScheme: (kIsWeb ? const ColorScheme.light() : const ColorScheme.dark()).copyWith(
      primary: kAccentRed,
      secondary: kAccentGreen,
      surface: kBombBody,
      onPrimary: kTextPrimary,
      onSecondary: kBackground,
      onSurface: kTextPrimary,
    ),
    textTheme: GoogleFonts.orbitronTextTheme(
      const TextTheme(
        displayLarge: TextStyle(color: kTextPrimary),
        displayMedium: TextStyle(color: kTextPrimary),
        displaySmall: TextStyle(color: kTextPrimary),
        headlineLarge: TextStyle(color: kTextPrimary),
        headlineMedium: TextStyle(color: kTextPrimary),
        headlineSmall: TextStyle(color: kTextPrimary),
        titleLarge: TextStyle(color: kTextPrimary),
        titleMedium: TextStyle(color: kTextPrimary),
        titleSmall: TextStyle(color: kTextPrimary),
        bodyLarge: TextStyle(color: kTextPrimary),
        bodyMedium: TextStyle(color: kTextPrimary),
        bodySmall: TextStyle(color: kTextSecondary),
        labelLarge: TextStyle(color: kTextPrimary),
        labelMedium: TextStyle(color: kTextPrimary),
        labelSmall: TextStyle(color: kTextSecondary),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kInputBg,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: kBombBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: kBombBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: kAccentRed, width: 2),
      ),
      hintStyle: const TextStyle(color: kTextSecondary),
      labelStyle: const TextStyle(color: kTextSecondary),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: kAccentRed,
        foregroundColor: kTextPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: GoogleFonts.orbitron(fontWeight: FontWeight.bold),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: kBackground,
      foregroundColor: kTextPrimary,
      elevation: 0,
      titleTextStyle: GoogleFonts.orbitron(
        color: kTextPrimary,
        fontSize: 18,
        fontWeight: FontWeight.bold,
      ),
    ),
  );
}
