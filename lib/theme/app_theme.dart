import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;

/// Semantic design tokens for UdharBook's Midnight-Blue visual identity
/// (plus paired light-mode tokens), exposed via `ThemeExtension` so widgets
/// can read theme-aware colors, gradients, borders, radii, and status accents.
@immutable
class UdharThemeTokens extends ThemeExtension<UdharThemeTokens> {
  const UdharThemeTokens({
    required this.backgroundPrimary,
    required this.backgroundSecondary,
    required this.elevatedSurface,
    required this.cardBackground,
    required this.inputBackground,
    required this.bottomNavBackground,
    required this.primaryBlue,
    required this.interactiveBlue,
    required this.lightBlue,
    required this.softHighlight,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.textDisabled,
    required this.receivable,
    required this.payable,
    required this.success,
    required this.warning,
    required this.error,
    required this.borderSubtle,
    required this.borderStandard,
    required this.borderHighlighted,
    required this.glassSurface,
    required this.backgroundGradient,
    required this.heroGradient,
    required this.cardGradient,
    required this.chartPalette,
  });

  final Color backgroundPrimary;
  final Color backgroundSecondary;
  final Color elevatedSurface;
  final Color cardBackground;
  final Color inputBackground;
  final Color bottomNavBackground;

  final Color primaryBlue;
  final Color interactiveBlue;
  final Color lightBlue;
  final Color softHighlight;

  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color textDisabled;

  final Color receivable;
  final Color payable;
  final Color success;
  final Color warning;
  final Color error;

  final Color borderSubtle;
  final Color borderStandard;
  final Color borderHighlighted;
  final Color glassSurface;

  final LinearGradient backgroundGradient;
  final LinearGradient heroGradient;
  final LinearGradient cardGradient;
  final List<Color> chartPalette;

  static const UdharThemeTokens dark = UdharThemeTokens(
    backgroundPrimary: Color(0xFF090A0C),
    backgroundSecondary: Color(0xFF101113),
    elevatedSurface: Color(0xFF161719),
    cardBackground: Color(0xFF15171A),
    inputBackground: Color(0xFF191C20),
    bottomNavBackground: Color(0xFF111315),
    primaryBlue: Color(0xFF75B9FF),
    interactiveBlue: Color(0xFF409CFF),
    lightBlue: Color(0xFFABD7FF),
    softHighlight: Color(0xFFC9E6FF),
    textPrimary: Color(0xFFF5F7FA),
    textSecondary: Color(0xFFA6AFBC),
    textMuted: Color(0xFF858F9D),
    textDisabled: Color(0xFF626B77),
    receivable: Color(0xFF83C6FF),
    payable: Color(0xFFFFADA3),
    success: Color(0xFF78D5AE),
    warning: Color(0xFFE8BF80),
    error: Color(0xFFFF8585),
    borderSubtle: Color(0x14FFFFFF), // White @ 8%
    borderStandard: Color(0x1FFFFFFF), // White @ 12%
    borderHighlighted: Color(0x38FFFFFF), // White @ 22%
    glassSurface: Color(0x0FFFFFFF), // White @ 6%
    backgroundGradient: LinearGradient(
      colors: [
        Color(0xFF090A0C),
        Color(0xFF0C0F14),
        Color(0xFF101113),
      ],
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
    ),
    heroGradient: LinearGradient(
      colors: [
        Color(0xFF09131D),
        Color(0xFF10253A),
        Color(0xFF193954),
        Color(0xFF285783),
        Color(0xFF478BCC),
      ],
      stops: [0.0, 0.25, 0.52, 0.78, 1.0],
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
    ),
    cardGradient: LinearGradient(
      colors: [
        Color(0xFF15171A),
        Color(0xFF12151A),
      ],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    chartPalette: [
      Color(0xFF409CFF),
      Color(0xFF75B9FF),
      Color(0xFF285783),
      Color(0xFFABD7FF),
      Color(0xFF5D92CC),
      Color(0xFF78D5AE),
      Color(0xFF83C6FF),
      Color(0xFFC9E6FF),
    ],
  );

  static const UdharThemeTokens light = UdharThemeTokens(
    backgroundPrimary: Color(0xFFF5F7FA),
    backgroundSecondary: Color(0xFFEDF1F6),
    elevatedSurface: Color(0xFFFFFFFF),
    cardBackground: Color(0xFFFFFFFF),
    inputBackground: Color(0xFFF0F3F8),
    bottomNavBackground: Color(0xFFFFFFFF),
    primaryBlue: Color(0xFF1E5CA8),
    interactiveBlue: Color(0xFF1D6FD1),
    lightBlue: Color(0xFF3E88DB),
    softHighlight: Color(0xFFE3EFFC),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF475569),
    textMuted: Color(0xFF64748B),
    textDisabled: Color(0xFF94A3B8),
    receivable: Color(0xFF1D6FD1),
    payable: Color(0xFFC2410C),
    success: Color(0xFF15803D),
    warning: Color(0xFFB45309),
    error: Color(0xFFDC2626),
    borderSubtle: Color(0x140F172A),
    borderStandard: Color(0x1F0F172A),
    borderHighlighted: Color(0x331D6FD1),
    glassSurface: Color(0xCCFFFFFF),
    backgroundGradient: LinearGradient(
      colors: [Color(0xFFF5F7FA), Color(0xFFEDF1F6)],
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
    ),
    heroGradient: LinearGradient(
      colors: [
        Color(0xFF09131D),
        Color(0xFF10253A),
        Color(0xFF193954),
        Color(0xFF285783),
        Color(0xFF478BCC),
      ],
      stops: [0.0, 0.25, 0.52, 0.78, 1.0],
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
    ),
    cardGradient: LinearGradient(
      colors: [Color(0xFFFFFFFF), Color(0xFFF8FAFC)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    chartPalette: [
      Color(0xFF1D6FD1),
      Color(0xFF3E88DB),
      Color(0xFF10253A),
      Color(0xFF60A5FA),
      Color(0xFF285783),
      Color(0xFF15803D),
      Color(0xFF478BCC),
      Color(0xFF93C5FD),
    ],
  );

  @override
  UdharThemeTokens copyWith({
    Color? backgroundPrimary,
    Color? backgroundSecondary,
    Color? elevatedSurface,
    Color? cardBackground,
    Color? inputBackground,
    Color? bottomNavBackground,
    Color? primaryBlue,
    Color? interactiveBlue,
    Color? lightBlue,
    Color? softHighlight,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? textDisabled,
    Color? receivable,
    Color? payable,
    Color? success,
    Color? warning,
    Color? error,
    Color? borderSubtle,
    Color? borderStandard,
    Color? borderHighlighted,
    Color? glassSurface,
    LinearGradient? backgroundGradient,
    LinearGradient? heroGradient,
    LinearGradient? cardGradient,
    List<Color>? chartPalette,
  }) {
    return UdharThemeTokens(
      backgroundPrimary: backgroundPrimary ?? this.backgroundPrimary,
      backgroundSecondary: backgroundSecondary ?? this.backgroundSecondary,
      elevatedSurface: elevatedSurface ?? this.elevatedSurface,
      cardBackground: cardBackground ?? this.cardBackground,
      inputBackground: inputBackground ?? this.inputBackground,
      bottomNavBackground: bottomNavBackground ?? this.bottomNavBackground,
      primaryBlue: primaryBlue ?? this.primaryBlue,
      interactiveBlue: interactiveBlue ?? this.interactiveBlue,
      lightBlue: lightBlue ?? this.lightBlue,
      softHighlight: softHighlight ?? this.softHighlight,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      textDisabled: textDisabled ?? this.textDisabled,
      receivable: receivable ?? this.receivable,
      payable: payable ?? this.payable,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      error: error ?? this.error,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderStandard: borderStandard ?? this.borderStandard,
      borderHighlighted: borderHighlighted ?? this.borderHighlighted,
      glassSurface: glassSurface ?? this.glassSurface,
      backgroundGradient: backgroundGradient ?? this.backgroundGradient,
      heroGradient: heroGradient ?? this.heroGradient,
      cardGradient: cardGradient ?? this.cardGradient,
      chartPalette: chartPalette ?? this.chartPalette,
    );
  }

  @override
  UdharThemeTokens lerp(ThemeExtension<UdharThemeTokens>? other, double t) {
    if (other is! UdharThemeTokens) return this;
    return UdharThemeTokens(
      backgroundPrimary: Color.lerp(backgroundPrimary, other.backgroundPrimary, t)!,
      backgroundSecondary: Color.lerp(backgroundSecondary, other.backgroundSecondary, t)!,
      elevatedSurface: Color.lerp(elevatedSurface, other.elevatedSurface, t)!,
      cardBackground: Color.lerp(cardBackground, other.cardBackground, t)!,
      inputBackground: Color.lerp(inputBackground, other.inputBackground, t)!,
      bottomNavBackground: Color.lerp(bottomNavBackground, other.bottomNavBackground, t)!,
      primaryBlue: Color.lerp(primaryBlue, other.primaryBlue, t)!,
      interactiveBlue: Color.lerp(interactiveBlue, other.interactiveBlue, t)!,
      lightBlue: Color.lerp(lightBlue, other.lightBlue, t)!,
      softHighlight: Color.lerp(softHighlight, other.softHighlight, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textDisabled: Color.lerp(textDisabled, other.textDisabled, t)!,
      receivable: Color.lerp(receivable, other.receivable, t)!,
      payable: Color.lerp(payable, other.payable, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      error: Color.lerp(error, other.error, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderStandard: Color.lerp(borderStandard, other.borderStandard, t)!,
      borderHighlighted: Color.lerp(borderHighlighted, other.borderHighlighted, t)!,
      glassSurface: Color.lerp(glassSurface, other.glassSurface, t)!,
      backgroundGradient: LinearGradient.lerp(backgroundGradient, other.backgroundGradient, t)!,
      heroGradient: LinearGradient.lerp(heroGradient, other.heroGradient, t)!,
      cardGradient: LinearGradient.lerp(cardGradient, other.cardGradient, t)!,
      chartPalette: t < 0.5 ? chartPalette : other.chartPalette,
    );
  }
}

class AppTheme {
  // ─── Midnight-Blue Design Tokens ─────────────────────────────────
  static const String fontFamily = 'Manrope';
  static const List<String> fontFallback = ['Segoe UI', 'Roboto', 'sans-serif'];

  // Radii
  static const double radiusSm = 10;
  static const double radiusMd = 14;
  static const double radiusLg = 18;
  static const double radiusXl = 22;
  static const double radiusPill = 32;

  // Backgrounds
  static const Color backgroundPrimary = Color(0xFF090A0C);
  static const Color backgroundSecondary = Color(0xFF101113);
  static const Color elevatedSurface = Color(0xFF161719);
  static const Color cardBackground = Color(0xFF15171A);
  static const Color inputBackground = Color(0xFF191C20);
  static const Color bottomNavBackground = Color(0xFF111315);

  // Midnight-Blue Gradient Stops
  static const Color midnightTop = Color(0xFF09131D);
  static const Color midnightUpperMid = Color(0xFF10253A);
  static const Color midnightMid = Color(0xFF193954);
  static const Color midnightLowerMid = Color(0xFF285783);
  static const Color midnightBottom = Color(0xFF478BCC);

  // Accents
  static const Color primaryBlue = Color(0xFF75B9FF);
  static const Color interactiveBlue = Color(0xFF409CFF);
  static const Color lightBlue = Color(0xFFABD7FF);
  static const Color softHighlight = Color(0xFFC9E6FF);

  // Text
  static const Color textPrimary = Color(0xFFF5F7FA);
  static const Color textSecondary = Color(0xFFA6AFBC);
  static const Color textMuted = Color(0xFF858F9D);
  static const Color textDisabled = Color(0xFF626B77);

  // Financial Status Colors
  static const Color receivable = Color(0xFF83C6FF);
  static const Color payable = Color(0xFFFFADA3);
  static const Color success = Color(0xFF78D5AE);
  static const Color warning = Color(0xFFE8BF80);
  static const Color error = Color(0xFFFF8585);

  // Borders & Glass
  static const Color borderSubtle = Color(0x14FFFFFF); // White @ 8%
  static const Color borderStandard = Color(0x1FFFFFFF); // White @ 12%
  static const Color borderHighlighted = Color(0x38FFFFFF); // White @ 22%

  // ─── Restrained Shadows ──────────────────────────────────────────
  static const List<BoxShadow> subtleShadow = [
    BoxShadow(
      color: Color(0x52000000),
      blurRadius: 18,
      offset: Offset(0, 6),
    ),
  ];

  // ─── Backward-Compatible Semantic Aliases ────────────────────────
  // Mapped to the new Midnight-Blue palette so every existing widget
  // adopts the new identity seamlessly without changing layout or logic.
  static const deepTeal = backgroundPrimary;
  static const darkTeal = backgroundSecondary;
  static const midTeal = elevatedSurface;
  static const emerald = interactiveBlue;
  static const brightEmerald = primaryBlue;
  static const softEmerald = lightBlue;
  static const ink = textPrimary;
  static const canvas = backgroundPrimary;
  static const surfaceCard = cardBackground;
  static const surfaceCardLight = inputBackground;
  static const amber = warning;
  static const muted = textMuted;
  static const mutedLight = textSecondary;
  static const borderColor = borderSubtle;
  static const borderLight = borderStandard;

  // ─── Glass Surface Colors ────────────────────────────────────────
  static Color glassWhite = Colors.white.withValues(alpha: 0.05);
  static Color glassBorder = Colors.white.withValues(alpha: 0.08);
  static Color glassHighlight = Colors.white.withValues(alpha: 0.04);
  static Color glassEmerald = interactiveBlue.withValues(alpha: 0.14);

  // ─── Gradients ───────────────────────────────────────────────────
  static const backgroundGradient = LinearGradient(
    colors: [backgroundPrimary, Color(0xFF0C0F14), backgroundSecondary],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const heroGradient = LinearGradient(
    colors: [
      midnightTop,
      midnightUpperMid,
      midnightMid,
      midnightLowerMid,
      midnightBottom,
    ],
    stops: [0.0, 0.25, 0.52, 0.78, 1.0],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const cardGradient = LinearGradient(
    colors: [cardBackground, Color(0xFF12151A)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Reads the active [UdharThemeTokens] extension (defaults to dark).
  static UdharThemeTokens tokensOf(BuildContext context) {
    return Theme.of(context).extension<UdharThemeTokens>() ??
        (Theme.of(context).brightness == Brightness.light
            ? UdharThemeTokens.light
            : UdharThemeTokens.dark);
  }

  // ─── Card Decoration Helpers ─────────────────────────────────────
  static BoxDecoration glassCard({
    double radius = radiusXl,
    Color? color,
    Border? border,
  }) =>
      BoxDecoration(
        color: color ?? glassWhite,
        borderRadius: BorderRadius.circular(radius),
        border: border ?? Border.all(color: borderSubtle, width: 1),
      );

  static BoxDecoration solidCard({
    double radius = radiusXl,
    Color? color,
  }) =>
      BoxDecoration(
        color: color ?? cardBackground,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderSubtle, width: 1),
      );

  static TextTheme _buildTextTheme({
    required Brightness brightness,
    required Color primaryText,
    required Color secondaryText,
    required Color mutedText,
  }) {
    final base = brightness == Brightness.dark
        ? ThemeData.dark().textTheme
        : ThemeData.light().textTheme;
    return base
        .copyWith(
          displayLarge: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 40,
            fontWeight: FontWeight.w300,
            letterSpacing: -1.2,
            color: primaryText,
          ),
          displayMedium: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 32,
            fontWeight: FontWeight.w300,
            letterSpacing: -0.9,
            color: primaryText,
          ),
          headlineMedium: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 24,
            fontWeight: FontWeight.w500,
            letterSpacing: -0.5,
            color: primaryText,
          ),
          titleLarge: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 18,
            fontWeight: FontWeight.w500,
            letterSpacing: -0.3,
            color: primaryText,
          ),
          titleMedium: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: primaryText,
          ),
          bodyLarge: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 14,
            fontWeight: FontWeight.w400,
            color: primaryText,
          ),
          bodyMedium: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 13,
            fontWeight: FontWeight.w400,
            color: secondaryText,
          ),
          bodySmall: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 11,
            fontWeight: FontWeight.w400,
            color: mutedText,
          ),
          labelLarge: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: primaryText,
          ),
          labelSmall: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: secondaryText,
          ),
        )
        .apply(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          bodyColor: primaryText,
          displayColor: primaryText,
        );
  }

  static ThemeData _buildTheme(UdharThemeTokens t, Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final colorScheme = isDark
        ? ColorScheme.dark(
            primary: t.interactiveBlue,
            onPrimary: const Color(0xFF06101B),
            primaryContainer: const Color(0xFF193954),
            onPrimaryContainer: t.softHighlight,
            secondary: t.primaryBlue,
            onSecondary: const Color(0xFF06101B),
            secondaryContainer: const Color(0xFF10253A),
            onSecondaryContainer: t.lightBlue,
            tertiary: t.success,
            onTertiary: const Color(0xFF061812),
            error: t.error,
            onError: const Color(0xFF1F0707),
            surface: t.cardBackground,
            onSurface: t.textPrimary,
            onSurfaceVariant: t.textSecondary,
            outline: t.borderStandard,
            outlineVariant: t.borderSubtle,
            surfaceContainerLowest: t.backgroundPrimary,
            surfaceContainerLow: t.backgroundSecondary,
            surfaceContainer: t.cardBackground,
            surfaceContainerHigh: t.elevatedSurface,
            surfaceContainerHighest: t.inputBackground,
          )
        : ColorScheme.light(
            primary: t.interactiveBlue,
            onPrimary: Colors.white,
            primaryContainer: t.softHighlight,
            onPrimaryContainer: const Color(0xFF09131D),
            secondary: t.primaryBlue,
            onSecondary: Colors.white,
            error: t.error,
            onError: Colors.white,
            surface: t.cardBackground,
            onSurface: t.textPrimary,
            onSurfaceVariant: t.textSecondary,
            outline: t.borderStandard,
            outlineVariant: t.borderSubtle,
          );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      scaffoldBackgroundColor: t.backgroundPrimary,
      colorScheme: colorScheme,
      extensions: [t],
      textTheme: _buildTextTheme(
        brightness: brightness,
        primaryText: t.textPrimary,
        secondaryText: t.textSecondary,
        mutedText: t.textMuted,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: t.textPrimary,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: t.cardBackground,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusXl),
          side: BorderSide(color: t.borderSubtle, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: t.inputBackground,
        hintStyle: TextStyle(color: t.textMuted, fontSize: 13),
        labelStyle: TextStyle(color: t.textSecondary, fontSize: 13),
        errorStyle: TextStyle(color: t.error, fontSize: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusLg - 2),
          borderSide: BorderSide(color: t.borderStandard),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusLg - 2),
          borderSide: BorderSide(color: t.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusLg - 2),
          borderSide: BorderSide(color: t.primaryBlue, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusLg - 2),
          borderSide: BorderSide(color: t.error, width: 1.2),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusLg - 2),
          borderSide: BorderSide(color: t.error, width: 1.4),
        ),
      ),
      dividerColor: t.borderSubtle,
      dialogTheme: DialogThemeData(
        backgroundColor: t.elevatedSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: t.borderStandard),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: t.elevatedSurface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: t.elevatedSurface,
        contentTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          color: t.textPrimary,
          fontSize: 13,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          side: BorderSide(color: t.borderStandard),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: t.inputBackground,
        selectedColor: t.interactiveBlue.withValues(alpha: isDark ? 0.22 : 0.14),
        labelStyle: TextStyle(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
          color: t.textPrimary,
          fontSize: 11,
        ),
        side: BorderSide(color: t.borderStandard),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusSm),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: t.elevatedSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: t.borderStandard),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return t.interactiveBlue.withValues(alpha: 0.25);
            }
            if (states.contains(WidgetState.pressed)) {
              return t.primaryBlue;
            }
            return t.interactiveBlue;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return t.textDisabled;
            }
            return isDark ? const Color(0xFF06101B) : Colors.white;
          }),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radiusMd),
            ),
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: t.interactiveBlue,
          foregroundColor: isDark ? const Color(0xFF06101B) : Colors.white,
          disabledBackgroundColor: t.interactiveBlue.withValues(alpha: 0.25),
          disabledForegroundColor: t.textDisabled,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: t.lightBlue,
          disabledForegroundColor: t.textDisabled,
          side: BorderSide(color: t.borderStandard),
          backgroundColor: t.glassSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: t.primaryBlue,
          disabledForegroundColor: t.textDisabled,
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        backgroundColor: t.cardBackground,
        collapsedBackgroundColor: t.cardBackground,
        iconColor: t.textSecondary,
        collapsedIconColor: t.textMuted,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusXl),
          side: BorderSide(color: t.borderSubtle, width: 1),
        ),
        collapsedShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusXl),
          side: BorderSide(color: t.borderSubtle, width: 1),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? t.primaryBlue : t.textMuted),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? t.interactiveBlue.withValues(alpha: 0.35)
                : t.inputBackground),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected)
                  ? t.interactiveBlue.withValues(alpha: 0.2)
                  : t.cardBackground),
          foregroundColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected)
                  ? t.softHighlight
                  : t.textSecondary),
          side: WidgetStateProperty.all(BorderSide(color: t.borderStandard)),
        ),
      ),
    );
  }

  /// New Midnight-Blue dark theme.
  static ThemeData get darkTheme =>
      _buildTheme(UdharThemeTokens.dark, Brightness.dark);

  /// Functional light theme paired with the blue visual identity.
  static ThemeData get lightTheme =>
      _buildTheme(UdharThemeTokens.light, Brightness.light);

  /// Primary application theme entry point (maps to the Midnight-Blue theme to
  /// preserve existing `AppTheme.light` references without altering behavior).
  static ThemeData get light => darkTheme;
}
