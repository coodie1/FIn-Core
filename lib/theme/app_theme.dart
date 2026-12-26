import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;

class AppTheme {
  // ─── Core palette ───────────────────────────────────────────────
  static const deepTeal = Color(0xFF0A1F1C);
  static const darkTeal = Color(0xFF0E2A25);
  static const midTeal = Color(0xFF13392F);
  static const emerald = Color(0xFF1B8E6E);
  static const brightEmerald = Color(0xFF22B88A);
  static const softEmerald = Color(0xFF30D9A3);
  static const ink = Color(0xFFF0F5F3);
  static const canvas = Color(0xFF0A1F1C);
  static const surfaceCard = Color(0xFF122D27);
  static const surfaceCardLight = Color(0xFF163830);
  static const amber = Color(0xFFF2B759);
  static const muted = Color(0xFF6B877D);
  static const mutedLight = Color(0xFF8FA9A0);
  static const borderColor = Color(0xFF1E4A3F);
  static const borderLight = Color(0xFF245A4D);

  // ─── Glass surface colors ──────────────────────────────────────
  static Color glassWhite = Colors.white.withValues(alpha: 0.06);
  static Color glassBorder = Colors.white.withValues(alpha: 0.10);
  static Color glassHighlight = Colors.white.withValues(alpha: 0.04);
  static Color glassEmerald = emerald.withValues(alpha: 0.15);

  // ─── Gradients ─────────────────────────────────────────────────
  static const backgroundGradient = LinearGradient(
    colors: [deepTeal, Color(0xFF0D2822), darkTeal],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const heroGradient = LinearGradient(
    colors: [Color(0xFF0F3D33), Color(0xFF16654F), Color(0xFF1B8E6E)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const cardGradient = LinearGradient(
    colors: [Color(0xFF132F28), Color(0xFF163A31)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // ─── Card decoration helpers ───────────────────────────────────
  static BoxDecoration glassCard({
    double radius = 22,
    Color? color,
    Border? border,
  }) =>
      BoxDecoration(
        color: color ?? glassWhite,
        borderRadius: BorderRadius.circular(radius),
        border: border ?? Border.all(color: glassBorder, width: 0.5),
      );

  static BoxDecoration solidCard({
    double radius = 22,
    Color? color,
  }) =>
      BoxDecoration(
        color: color ?? surfaceCard,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor, width: 0.5),
      );

  static TextTheme _buildTextTheme() {
    // Inter font files are not bundled in pubspec assets. Avoid calling
    // GoogleFonts.interTextTheme(), which fires an unawaited async font fetch
    // that throws unhandled errors on offline cold starts and in widget tests.
    return ThemeData.dark().textTheme.apply(
          bodyColor: ink,
          displayColor: ink,
          fontFamilyFallback: const ['Inter', 'Roboto', 'Segoe UI', 'sans-serif'],
        );
  }

  // ─── Theme data ────────────────────────────────────────────────
  static ThemeData get light => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: canvas,
        colorScheme: ColorScheme.fromSeed(
          seedColor: emerald,
          brightness: Brightness.dark,
          primary: emerald,
          secondary: amber,
          surface: surfaceCard,
          onSurface: ink,
        ),
        textTheme: _buildTextTheme(),
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: CupertinoPageTransitionsBuilder(),
            TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
            TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
          },
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          foregroundColor: ink,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
        ),
        cardTheme: CardThemeData(
          color: surfaceCard,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: borderColor, width: 0.5),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: surfaceCard,
          hintStyle: const TextStyle(color: muted, fontSize: 13),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: borderColor),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: borderColor),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: emerald, width: 1.5),
          ),
        ),
        dividerColor: borderColor,
        dialogTheme: DialogThemeData(
          backgroundColor: darkTeal,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: borderColor),
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: surfaceCardLight,
          contentTextStyle: const TextStyle(color: ink),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          behavior: SnackBarBehavior.floating,
        ),
        chipTheme: ChipThemeData(
          backgroundColor: surfaceCard,
          selectedColor: glassEmerald,
          labelStyle: const TextStyle(color: ink, fontSize: 11),
          side: BorderSide(color: borderColor),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        popupMenuTheme: PopupMenuThemeData(
          color: darkTeal,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: borderColor),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: emerald,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: emerald,
            side: BorderSide(color: borderColor),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: brightEmerald,
          ),
        ),
        expansionTileTheme: ExpansionTileThemeData(
          backgroundColor: surfaceCard,
          collapsedBackgroundColor: surfaceCard,
          iconColor: mutedLight,
          collapsedIconColor: muted,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: borderColor, width: 0.5),
          ),
          collapsedShape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: borderColor, width: 0.5),
          ),
        ),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected) ? emerald : muted),
          trackColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected)
                  ? emerald.withValues(alpha: 0.3)
                  : surfaceCard),
        ),
        segmentedButtonTheme: SegmentedButtonThemeData(
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.selected)
                    ? glassEmerald
                    : surfaceCard),
            foregroundColor: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.selected)
                    ? brightEmerald
                    : mutedLight),
            side: WidgetStateProperty.all(BorderSide(color: borderColor)),
          ),
        ),
      );
}
