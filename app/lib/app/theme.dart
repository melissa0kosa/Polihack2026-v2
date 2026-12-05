import 'package:material_ui/material_ui.dart';

import 'theme_mode.dart';

/// The six-step monochrome scale of one theme: warm cream and warm gray with
/// a subtle blue tint. Never pure black or pure white.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.background,
    required this.surface,
    required this.raised,
    required this.border,
    required this.muted,
    required this.subtle,
    required this.ink,
    required this.leftAlignReading,
  });

  /// "Warm Cream & Cool Pebble".
  static const light = AppPalette(
    background: Color(0xFFF4EFE6),
    surface: Color(0xFFEAE4D9),
    raised: Color(0xFFF9F6F0),
    border: Color(0xFFC5C8CC),
    muted: Color(0xFF6B727A),
    subtle: Color(0xFF363D45),
    ink: Color(0xFF1B222A),
    leftAlignReading: false,
  );

  /// "Deep Slate & Warm Cream".
  static const dark = AppPalette(
    background: Color(0xFF15191E),
    surface: Color(0xFF1E242B),
    raised: Color(0xFF262D35),
    border: Color(0xFF39424D),
    muted: Color(0xFF9AA3AE),
    subtle: Color(0xFFD5D0C5),
    ink: Color(0xFFEFE9DC),
    leftAlignReading: false,
  );

  /// Main page background.
  final Color background;

  /// Secondary surfaces: sidebar, chips, selected states.
  final Color surface;

  /// Cards that sit on top of the background.
  final Color raised;

  /// Borders, dividers and the low-opacity card patterns.
  final Color border;

  /// Secondary text and icons.
  final Color muted;

  /// Subheadings and secondary controls.
  final Color subtle;

  /// Primary text and active states.
  final Color ink;

  /// True with a reading font (Atkinson, OpenDyslexic): reading blocks such
  /// as flashcards switch from centred to left-aligned text.
  final bool leftAlignReading;

  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  @override
  AppPalette copyWith({bool? leftAlignReading}) => AppPalette(
    background: background,
    surface: surface,
    raised: raised,
    border: border,
    muted: muted,
    subtle: subtle,
    ink: ink,
    leftAlignReading: leftAlignReading ?? this.leftAlignReading,
  );

  @override
  AppPalette lerp(AppPalette? other, double t) {
    if (other == null) return this;
    return AppPalette(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      raised: Color.lerp(raised, other.raised, t)!,
      border: Color.lerp(border, other.border, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      subtle: Color.lerp(subtle, other.subtle, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      leftAlignReading: t < 0.5 ? leftAlignReading : other.leftAlignReading,
    );
  }
}

/// Light and dark themes shared by every screen.
abstract final class AppTheme {
  /// Fallback when a bundled font (`assets/fonts`, SIL OFL) lacks a glyph.
  static const _fallback = ['Atkinson Hyperlegible', 'sans-serif'];

  static final ThemeData light = build(Brightness.light);
  static final ThemeData dark = build(Brightness.dark);

  static ThemeData build(
    Brightness brightness, {
    UserPrefs prefs = const UserPrefs(),
  }) {
    final family = prefs.font.family;
    final isDark = brightness == Brightness.dark;
    final p = (isDark ? AppPalette.dark : AppPalette.light).copyWith(
      leftAlignReading: family != null,
    );
    // Muted brick: errors must still read as errors, without a bright accent.
    final error = isDark ? const Color(0xFFD9A59E) : const Color(0xFF8A4B45);

    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.ink,
      onPrimary: p.background,
      primaryContainer: p.surface,
      onPrimaryContainer: p.ink,
      secondary: p.subtle,
      onSecondary: p.background,
      secondaryContainer: p.surface,
      onSecondaryContainer: p.ink,
      tertiary: p.muted,
      onTertiary: p.background,
      tertiaryContainer: p.raised,
      onTertiaryContainer: p.subtle,
      error: error,
      onError: p.background,
      errorContainer: Color.alphaBlend(error.withValues(alpha: 0.14), p.raised),
      onErrorContainer: error,
      surface: p.background,
      onSurface: p.ink,
      onSurfaceVariant: p.muted,
      surfaceContainerLowest: p.raised,
      surfaceContainerLow: p.raised,
      surfaceContainer: Color.lerp(p.raised, p.surface, 0.5),
      surfaceContainerHigh: p.surface,
      surfaceContainerHighest: p.surface,
      surfaceTint: Colors.transparent,
      outline: p.border,
      outlineVariant: Color.lerp(p.border, p.surface, 0.5),
      shadow: isDark ? const Color(0xFF0B0E11) : const Color(0xFF1B222A),
      scrim: isDark ? const Color(0xFF0B0E11) : const Color(0xFF1B222A),
      inverseSurface: p.ink,
      onInverseSurface: p.background,
      inversePrimary: p.raised,
    );

    final base = ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      fontFamily: family,
      fontFamilyFallback: family != null ? _fallback : null,
      pageTransitionsTheme: prefs.reduceMotion
          ? PageTransitionsTheme(
              builders: {
                for (final platform in TargetPlatform.values)
                  platform: const _NoTransitionsBuilder(),
              },
            )
          : null,
    );
    final text = _textTheme(base.textTheme, p, prefs);
    final radius = BorderRadius.circular(16);
    final pill = const StadiumBorder();

    return base.copyWith(
      extensions: [p],
      scaffoldBackgroundColor: p.background,
      canvasColor: p.background,
      textTheme: text,
      dividerColor: p.border,
      dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
      iconTheme: IconThemeData(color: p.muted),
      appBarTheme: AppBarTheme(
        backgroundColor: p.background,
        foregroundColor: p.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: text.titleLarge,
      ),
      cardTheme: CardThemeData(
        color: p.raised,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: p.border),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.surface,
        selectedColor: p.ink,
        secondarySelectedColor: p.ink,
        labelStyle: text.labelLarge?.copyWith(color: p.subtle),
        secondaryLabelStyle: text.labelLarge?.copyWith(color: p.background),
        side: BorderSide(color: p.border),
        shape: pill,
        checkmarkColor: p.background,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: p.surface,
        indicatorColor: p.raised,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: p.border),
        ),
        selectedIconTheme: IconThemeData(color: p.ink),
        unselectedIconTheme: IconThemeData(color: p.muted),
        selectedLabelTextStyle: text.labelLarge?.copyWith(
          color: p.ink,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: text.labelLarge?.copyWith(color: p.muted),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: p.surface,
        indicatorColor: p.raised,
        surfaceTintColor: Colors.transparent,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.ink,
          foregroundColor: p.background,
          shape: pill,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.ink,
          side: BorderSide(color: p.border),
          shape: pill,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: p.subtle, shape: pill),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.ink : p.raised,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.background : p.subtle,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: p.border)),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.ink,
        linearTrackColor: p.surface,
        circularTrackColor: p.surface,
        linearMinHeight: 6,
        borderRadius: BorderRadius.circular(3),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.ink : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll(p.background),
        side: BorderSide(color: p.muted, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.background : p.muted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.ink : p.surface,
        ),
        trackOutlineColor: WidgetStatePropertyAll(p.border),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: p.raised,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.ink, width: 1.5),
        ),
      ),
      listTileTheme: ListTileThemeData(iconColor: p.muted, textColor: p.ink),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.ink,
        contentTextStyle: text.bodyMedium?.copyWith(color: p.background),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: p.ink,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: text.bodySmall?.copyWith(color: p.background),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.raised,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    );
  }

  /// Ink for text, subtle for subheadings. Line height and letter spacing
  /// follow the reading preferences.
  static TextTheme _textTheme(TextTheme t, AppPalette p, UserPrefs prefs) {
    // OpenDyslexic letters are much larger than other fonts at the same size.
    final factor = prefs.font == ReadingFont.openDyslexic ? 0.86 : 1.0;
    // ThemeData's text theme has no sizes yet (Theme adds them later), so
    // start from the Material 3 sizes before scaling.
    t = Typography.englishLike2021.merge(t).apply(fontSizeFactor: factor);
    // ~6% of the font size: noticeably airier without breaking words apart.
    double? spacing(TextStyle? s, double? normal) =>
        prefs.wideLetterSpacing ? (s?.fontSize ?? 14) * 0.06 : normal;

    TextStyle? read(TextStyle? s, Color color) => s?.copyWith(
      color: color,
      height: prefs.lineSpacing.height,
      letterSpacing: spacing(s, null),
    );
    TextStyle? head(TextStyle? s, Color color) => s?.copyWith(
      color: color,
      fontWeight: FontWeight.w600,
      height: prefs.lineSpacing == LineSpacing.relaxed ? 1.35 : null,
      letterSpacing: spacing(s, -0.2),
    );
    TextStyle? label(TextStyle? s, Color color, double normal) =>
        s?.copyWith(color: color, letterSpacing: spacing(s, normal));

    return t.copyWith(
      displaySmall: head(t.displaySmall, p.ink),
      headlineLarge: head(t.headlineLarge, p.ink),
      headlineMedium: head(t.headlineMedium, p.ink),
      headlineSmall: head(t.headlineSmall, p.ink),
      titleLarge: head(t.titleLarge, p.ink),
      titleMedium: read(
        t.titleMedium,
        p.subtle,
      )?.copyWith(fontWeight: FontWeight.w600),
      titleSmall: read(
        t.titleSmall,
        p.subtle,
      )?.copyWith(fontWeight: FontWeight.w600),
      bodyLarge: read(t.bodyLarge, p.ink),
      bodyMedium: read(t.bodyMedium, p.ink),
      bodySmall: read(t.bodySmall, p.muted),
      labelLarge: label(t.labelLarge, p.subtle, 0.1),
      labelMedium: label(t.labelMedium, p.muted, 0.2),
      labelSmall: label(t.labelSmall, p.muted, 0.4),
    );
  }
}

/// Page changes without animation ("Reduce motion").
class _NoTransitionsBuilder extends PageTransitionsBuilder {
  const _NoTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}
