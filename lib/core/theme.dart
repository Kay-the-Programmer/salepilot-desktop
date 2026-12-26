import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Design tokens — keep visual choices in one place.
///
/// Implements the **Velocity POS** design system (see DESIGN.md):
/// deep navy primary, vibrant orange kept for money, a cool-gray canvas, and
/// the web app's own typeface and icons. Shapes follow Google's Material 3:
/// round buttons, soft cards, flat surfaces with at most one hairline.
class AppTokens {
  // ---------------------------------------------------------------------------
  // Brand palette — anchored by the logo's deep navy + vibrant orange.
  // ---------------------------------------------------------------------------
  /// Deep navy — navigation, structural headers, primary actions.
  static const Color brandPrimary = Color(0xFF002B6B);
  /// Lighter navy used as the primary tone in dark mode.
  static const Color brandPrimaryDark = Color(0xFFB0C6FF);
  /// Vibrant orange — reserved for "conversion" actions (Checkout / Pay /
  /// Finalize / New Sale). Do not use for ambient UI.
  static const Color brandSecondary = Color(0xFFFF7F27);

  // Semantic colors — high saturation for instant recognition.
  static const Color brandSuccess = Color(0xFF16A34A); // green-600
  static const Color brandWarning = Color(0xFFF59E0B); // amber-500
  static const Color brandDanger = Color(0xFFBA1A1A); // velocity error

  // ---------------------------------------------------------------------------
  // Radii, smallest to largest. Buttons, search and filters are fully round.
  // ---------------------------------------------------------------------------
  static const double radiusSm = 8; // small tiles, tags
  static const double radiusMd = 12; // fields, boxes inside a card
  static const double radiusLg = 16; // cards, rows
  static const double radiusXl = 20; // badges
  static const double radius2xl = 28; // dialogs
  static const double radiusFull = 999;

  // ---------------------------------------------------------------------------
  // Spacing — 16px gutter, 24px edge margin, touch-first 48px targets.
  // ---------------------------------------------------------------------------
  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16; // gutter
  static const double s5 = 20;
  static const double s6 = 24; // edge margin
  static const double s8 = 32;
  static const double s10 = 40;
  static const double s12 = 48; // touch target min

  /// Minimum interactive target — every tappable element should reach this.
  static const double touchTarget = 48;
  /// Touch-friendly input field height.
  static const double inputHeight = 56;

  // ---------------------------------------------------------------------------
  // Typography — the face the web app renders. The one place it is named: change
  // it here and in pubspec.yaml, and every screen follows.
  // ---------------------------------------------------------------------------
  static const String fontFamily = 'Plus Jakarta Sans';
  static const List<String> fontFallback = ['Segoe UI', 'Roboto', 'Helvetica'];

  /// Tabular figures — keep prices/quantities vertically aligned in lists.
  static const TextStyle numeral = TextStyle(
    fontFeatures: [FontFeature.tabularFigures()],
    fontFamily: fontFamily,
    fontFamilyFallback: fontFallback,
  );

  // ---------------------------------------------------------------------------
  // Motion — quick, snappy transitions to keep the UI feeling responsive.
  // ---------------------------------------------------------------------------
  static const Duration motionFast = Duration(milliseconds: 140);
  static const Duration motionMedium = Duration(milliseconds: 240);
}

class AppTheme {
  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  /// Orange "action" button style — reserved for conversion CTAs (Charge,
  /// Pay, Finalize, New Sale). Pass the current [scheme] so disabled states
  /// read correctly against the surface.
  static ButtonStyle actionButton(ColorScheme scheme) => FilledButton.styleFrom(
        backgroundColor: AppTokens.brandSecondary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: scheme.surfaceContainerHigh,
        disabledForegroundColor: scheme.onSurfaceVariant,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: const StadiumBorder(),
        textStyle: _label(16, FontWeight.w700),
        minimumSize: const Size(0, AppTokens.touchTarget),
      );

  static TextStyle _label(double size, FontWeight weight) => TextStyle(
        fontFamily: AppTokens.fontFamily,
        fontFamilyFallback: AppTokens.fontFallback,
        fontSize: size,
        fontWeight: weight,
        letterSpacing: 0,
      );

  static ColorScheme _lightScheme() => const ColorScheme(
        brightness: Brightness.light,
        primary: AppTokens.brandPrimary,
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFF1A428A),
        onPrimaryContainer: Color(0xFF91B1FF),
        secondary: AppTokens.brandSecondary,
        onSecondary: Color(0xFFFFFFFF),
        // Material paints whatever is selected with this pair. The brand's own
        // value is the orange, which is kept for money, so it is the navy tint.
        secondaryContainer: Color(0xFFD9E2FF),
        onSecondaryContainer: Color(0xFF002B6B),
        tertiary: Color(0xFF1F2F4E),
        onTertiary: Color(0xFFFFFFFF),
        tertiaryContainer: Color(0xFF364566),
        onTertiaryContainer: Color(0xFFA4B3DA),
        error: AppTokens.brandDanger,
        onError: Color(0xFFFFFFFF),
        errorContainer: Color(0xFFFFDAD6),
        onErrorContainer: Color(0xFF93000A),
        surface: Color(0xFFF7FAFC),
        onSurface: Color(0xFF181C1E),
        surfaceDim: Color(0xFFD7DADC),
        surfaceBright: Color(0xFFF7FAFC),
        surfaceContainerLowest: Color(0xFFFFFFFF),
        surfaceContainerLow: Color(0xFFF1F4F6),
        surfaceContainer: Color(0xFFEBEEF0),
        surfaceContainerHigh: Color(0xFFE5E9EB),
        surfaceContainerHighest: Color(0xFFE0E3E5),
        onSurfaceVariant: Color(0xFF434651),
        outline: Color(0xFF747782),
        outlineVariant: Color(0xFFE2E8F0), // the hairline in DESIGN.md
        inverseSurface: Color(0xFF2D3133),
        onInverseSurface: Color(0xFFEEF1F3),
        inversePrimary: Color(0xFFB0C6FF),
        surfaceTint: Color(0xFF395CA5),
        shadow: Color(0xFF000000),
        scrim: Color(0xFF000000),
      );

  static ColorScheme _darkScheme() => ColorScheme.fromSeed(
        seedColor: AppTokens.brandPrimary,
        brightness: Brightness.dark,
      ).copyWith(
        primary: AppTokens.brandPrimaryDark,
        onPrimary: const Color(0xFF002B6B),
        secondary: AppTokens.brandSecondary,
        onSecondary: Colors.white,
        secondaryContainer: const Color(0xFF1C448C),
        onSecondaryContainer: const Color(0xFFD9E2FF),
        error: const Color(0xFFFFB4AB),
        surface: const Color(0xFF0F1316),
        surfaceContainerLowest: const Color(0xFF14181B),
        surfaceContainerLow: const Color(0xFF1A1F22),
        surfaceContainer: const Color(0xFF1E2327),
        surfaceContainerHigh: const Color(0xFF252B30),
        surfaceContainerHighest: const Color(0xFF2F353B),
        outline: const Color(0xFF8C9199),
        outlineVariant: const Color(0xFF2D3338),
      );

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme = isDark ? _darkScheme() : _lightScheme();

    final baseText = (isDark ? Typography.whiteMountainView : Typography.blackMountainView)
        .apply(fontFamily: AppTokens.fontFamily, fontFamilyFallback: AppTokens.fontFallback);

    TextStyle type(double size, double line, FontWeight weight) => _label(size, weight).copyWith(
          height: line / size,
          letterSpacing: size >= 20 ? -0.02 * size : 0,
          color: scheme.onSurface,
        );
    final textTheme = baseText.copyWith(
      // display-price: readable from a distance for operator and customer.
      displayLarge: type(48, 56, FontWeight.w700),
      displayMedium: type(36, 44, FontWeight.w700),
      displaySmall: type(28, 36, FontWeight.w700),
      headlineLarge: type(32, 40, FontWeight.w600),
      headlineMedium: type(24, 32, FontWeight.w600),
      headlineSmall: type(20, 28, FontWeight.w600),
      titleLarge: type(20, 28, FontWeight.w600),
      titleMedium: type(16, 24, FontWeight.w600),
      titleSmall: type(14, 20, FontWeight.w600),
      bodyLarge: type(16, 24, FontWeight.w400),
      bodyMedium: type(14, 20, FontWeight.w400),
      bodySmall: type(13, 18, FontWeight.w400),
      labelLarge: type(14, 20, FontWeight.w600),
      labelMedium: type(13, 18, FontWeight.w500),
      labelSmall: type(12, 16, FontWeight.w500),
    );

    OutlineInputBorder edge(Color color, [double width = 2]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          borderSide: BorderSide(color: color, width: width),
        );
    const buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 12);

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      canvasColor: scheme.surfaceContainerLowest,
      fontFamily: AppTokens.fontFamily,
      fontFamilyFallback: AppTokens.fontFallback,
      // Standard, not the platform's compact: tills are touch screens.
      visualDensity: VisualDensity.standard,
      splashFactory: InkSparkle.splashFactory,
      hoverColor: scheme.onSurface.withValues(alpha: 0.05),
      textTheme: textTheme,
      iconTheme: IconThemeData(
        size: 22,
        color: scheme.onSurfaceVariant,
        fill: 0,
        weight: 400,
        grade: 0,
        opticalSize: 24,
      ),
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) => const Icon(Symbols.arrow_back_rounded),
        closeButtonIconBuilder: (_) => const Icon(Symbols.close_rounded),
      ),
      // The bar is the page: same colour, no line, a large plain title.
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        toolbarHeight: 72,
        titleSpacing: AppTokens.s6,
        centerTitle: false,
        titleTextStyle: textTheme.headlineMedium?.copyWith(fontSize: 22),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLowest,
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      listTileTheme: ListTileThemeData(
        selectedTileColor: scheme.secondaryContainer,
        iconColor: scheme.onSurfaceVariant,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
        titleTextStyle: textTheme.bodyLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
        subtitleTextStyle: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        barrierColor: Colors.black.withValues(alpha: 0.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radius2xl)),
        titleTextStyle: textTheme.headlineSmall?.copyWith(fontSize: 22),
        contentTextStyle: textTheme.bodyMedium?.copyWith(fontSize: 15, height: 1.5),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: buttonPadding,
          shape: const StadiumBorder(),
          textStyle: _label(14, FontWeight.w600),
          minimumSize: const Size(0, 44),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.primary,
          padding: buttonPadding,
          shape: const StadiumBorder(),
          textStyle: _label(14, FontWeight.w600),
          side: BorderSide(color: isDark ? scheme.outline : const Color(0xFFC4C6D2)),
          minimumSize: const Size(0, 44),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: const StadiumBorder(),
          textStyle: _label(14, FontWeight.w600),
          minimumSize: const Size(0, 44),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: scheme.onSurfaceVariant,
          shape: const CircleBorder(),
          minimumSize: const Size(44, 44),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: scheme.onSurfaceVariant,
          selectedBackgroundColor: scheme.secondaryContainer,
          selectedForegroundColor: scheme.onSecondaryContainer,
          side: BorderSide(color: isDark ? scheme.outline : const Color(0xFFC4C6D2)),
          shape: const StadiumBorder(),
          textStyle: _label(14, FontWeight.w600),
          minimumSize: const Size(0, 44),
        ),
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Colors.transparent : scheme.outline,
        ),
      ),
      // Fields are a soft filled box; the one being typed in gets an edge.
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        hoverColor: scheme.surfaceContainer,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: edge(Colors.transparent),
        enabledBorder: edge(Colors.transparent),
        disabledBorder: edge(Colors.transparent),
        focusedBorder: edge(scheme.primary),
        errorBorder: edge(scheme.error, 1),
        focusedErrorBorder: edge(scheme.error),
        labelStyle: _label(15, FontWeight.w400).copyWith(color: scheme.onSurfaceVariant),
        hintStyle: _label(15, FontWeight.w400).copyWith(color: scheme.onSurfaceVariant.withValues(alpha: 0.75)),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: Colors.transparent,
        selectedColor: scheme.secondaryContainer,
        labelStyle: _label(13, FontWeight.w500).copyWith(color: scheme.onSurface),
        secondaryLabelStyle: _label(13, FontWeight.w600).copyWith(color: scheme.onSecondaryContainer),
        side: BorderSide(color: isDark ? scheme.outline : const Color(0xFFC4C6D2)),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        showCheckmark: false,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1, space: 1),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainer,
        strokeCap: StrokeCap.round,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 400),
        textStyle: _label(12, FontWeight.w500).copyWith(color: scheme.onInverseSurface),
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: _label(14, FontWeight.w500).copyWith(color: scheme.onInverseSurface),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
        elevation: 2,
        actionTextColor: scheme.inversePrimary,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        elevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.3),
        menuPadding: const EdgeInsets.symmetric(vertical: 8),
        labelTextStyle: WidgetStatePropertyAll(textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusLg)),
      ),
    );
  }
}
