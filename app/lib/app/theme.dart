import 'package:material_ui/material_ui.dart';

import 'theme_mode.dart';
import 'theme_soft.dart';

/// The six-step monochrome scale of one theme: warm cream and warm gray with
/// a subtle blue tint. Never pure black or pure white.
///
/// Plus two meaning colours, used sparingly (about 10% of the screen):
/// [spark], the amber of the bulb's spark, for "next", "suggested",
/// progress and focus; and [done], a calm teal, for done / ready /
/// mastered. Errors keep the theme's error colour. Both are tuned per
/// theme and reach 4.5:1 on every surface, including their own soft tints,
/// so they also work as text. Show them next to an icon or label, never
/// as the only sign of a state.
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
    this.patterns = true,
    required this.spark,
    required this.sparkSoft,
    required this.onSpark,
    required this.done,
    required this.doneSoft,
    Color? accent,
    Color? accentSoft,
    Color? onAccent,
  }) : accent = accent ?? ink,
       accentSoft = accentSoft ?? surface,
       onAccent = onAccent ?? background;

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
    // Deeper, less saturated amber so it doesn't glow on cream.
    spark: Color(0xFF85570F),
    sparkSoft: Color(0xFFE9E0D0),
    onSpark: Color(0xFFF9F6F0),
    done: Color(0xFF36695C),
    doneSoft: Color(0xFFDEE2DB),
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
    // Lighter, slightly muted amber so it doesn't vibrate on slate.
    spark: Color(0xFFD9B06A),
    sparkSoft: Color(0xFF383A3A),
    onSpark: Color(0xFF15191E),
    done: Color(0xFF8DC1B1),
    doneSoft: Color(0xFF303C41),
  );

  /// Amber for small things that mean "next" or "suggested": icons,
  /// progress, the active tab, focus, streaks. Never large fills.
  final Color spark;

  /// A few percent of [spark] over [raised] (14% light, 10% dark): chips
  /// and highlighted cards.
  final Color sparkSoft;

  /// Text and icons on a solid [spark] fill.
  final Color onSpark;

  /// Calm teal for done, ready and mastered.
  final Color done;

  /// A few percent of [done] over [raised], like [sparkSoft].
  final Color doneSoft;

  /// Active states: buttons, progress, selection. Equals [ink] in the
  /// neutral palette.
  final Color accent;

  /// Soft tint of [accent] for highlighted surfaces and icon chips.
  final Color accentSoft;

  /// Text and icons on [accent].
  final Color onAccent;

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

  /// Draw the quiet background patterns and glows ([UserPrefs.showPatterns]).
  final bool patterns;

  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  @override
  AppPalette copyWith({bool? leftAlignReading, bool? patterns}) => AppPalette(
    background: background,
    surface: surface,
    raised: raised,
    border: border,
    muted: muted,
    subtle: subtle,
    ink: ink,
    accent: accent,
    accentSoft: accentSoft,
    onAccent: onAccent,
    spark: spark,
    sparkSoft: sparkSoft,
    onSpark: onSpark,
    done: done,
    doneSoft: doneSoft,
    leftAlignReading: leftAlignReading ?? this.leftAlignReading,
    patterns: patterns ?? this.patterns,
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
      accent: Color.lerp(accent, other.accent, t),
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t),
      onAccent: Color.lerp(onAccent, other.onAccent, t),
      spark: Color.lerp(spark, other.spark, t)!,
      sparkSoft: Color.lerp(sparkSoft, other.sparkSoft, t)!,
      onSpark: Color.lerp(onSpark, other.onSpark, t)!,
      done: Color.lerp(done, other.done, t)!,
      doneSoft: Color.lerp(doneSoft, other.doneSoft, t)!,
      leftAlignReading: t < 0.5 ? leftAlignReading : other.leftAlignReading,
      patterns: t < 0.5 ? patterns : other.patterns,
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
      // The accessibility fonts read better left-aligned; Inter and the
      // system font keep centred cards.
      leftAlignReading:
          prefs.font == ReadingFont.atkinson ||
          prefs.font == ReadingFont.openDyslexic,
      patterns: prefs.showPatterns,
    );
    // Muted brick: errors must still read as errors, without a bright accent.
    final error = isDark ? const Color(0xFFD9A59E) : const Color(0xFF8A4B45);

    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.accent,
      onPrimary: p.onAccent,
      primaryContainer: p.accentSoft,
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
    // Small, consistent corners instead of pills and bubbles everywhere.
    final radius = BorderRadius.circular(10);
    final pill = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
    // Soft depth (neumorphism, kept gentle): cards lift off the page with a
    // highlight and a shade instead of a hard outline; fields sit pressed in.
    final soft = Soft.colors(brightness);
    final hairline = Soft.hairline(p.border);
    final pressedIn = Color.lerp(p.background, p.surface, 0.55)!;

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
        shape: SoftBorder(
          borderRadius: radius,
          side: BorderSide(color: hairline),
          highlight: soft.highlight,
          shade: soft.shade,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.surface,
        selectedColor: p.accent,
        secondarySelectedColor: p.accent,
        labelStyle: text.labelLarge?.copyWith(color: p.subtle),
        secondaryLabelStyle: text.labelLarge?.copyWith(color: p.onAccent),
        side: BorderSide(color: p.border),
        shape: pill,
        showCheckmark: false,
        checkmarkColor: p.onAccent,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: p.surface,
        indicatorColor: p.accentSoft,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        selectedIconTheme: IconThemeData(color: p.accent),
        unselectedIconTheme: IconThemeData(color: p.muted),
        selectedLabelTextStyle: text.labelLarge?.copyWith(
          color: p.ink,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: text.labelLarge?.copyWith(color: p.muted),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: p.surface,
        indicatorColor: p.accentSoft,
        surfaceTintColor: Colors.transparent,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: p.onAccent,
          shape: pill,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.ink,
          side: BorderSide(color: Color.lerp(p.border, p.background, 0.25)!),
          shape: pill,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        // Accent and semi-bold, so a text button never reads as plain text.
        style: TextButton.styleFrom(
          foregroundColor: p.accent,
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
          shape: pill,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.accent : p.raised,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.onAccent : p.subtle,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: p.border)),
        ),
      ),
      // Progress and focus are amber, like the bulb's spark.
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.spark,
        linearTrackColor: p.sparkSoft,
        circularTrackColor: p.sparkSoft,
        linearMinHeight: 6,
        borderRadius: BorderRadius.circular(3),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) =>
              s.contains(WidgetState.selected) ? p.accent : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll(p.onAccent),
        side: BorderSide(color: p.muted, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.onAccent : p.muted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.accent : p.surface,
        ),
        trackOutlineColor: WidgetStatePropertyAll(p.border),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: pressedIn,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: p.spark, width: 1.5),
        ),
      ),
      listTileTheme: ListTileThemeData(iconColor: p.muted, textColor: p.ink),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.ink,
        contentTextStyle: text.bodyMedium?.copyWith(color: p.background),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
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
    // Headings in a modern geometric sans (Plus Jakarta Sans), bold and a
    // little tight; body text keeps the reading font. OpenDyslexic readers
    // keep it everywhere.
    final display = prefs.font != ReadingFont.openDyslexic;
    TextStyle? head(TextStyle? s, Color color) => s?.copyWith(
      color: color,
      fontFamily: display ? 'Plus Jakarta Sans' : null,
      fontFamilyFallback: display ? _fallback : null,
      fontWeight: FontWeight.w700,
      fontVariations: display ? const [FontVariation('wght', 700)] : null,
      height: prefs.lineSpacing == LineSpacing.relaxed ? 1.35 : null,
      letterSpacing: spacing(s, display ? -0.4 : -0.2),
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
      labelSmall: label(t.labelSmall, p.muted, 0.2),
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
