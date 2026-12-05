import 'package:material_ui/material_ui.dart';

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
    required this.dyslexic,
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
    dyslexic: false,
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
    dyslexic: false,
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

  /// Whether the dyslexia-friendly reading font is on. Reading blocks use it
  /// to switch from centred to left-aligned text.
  final bool dyslexic;

  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  @override
  AppPalette copyWith({bool? dyslexic}) => AppPalette(
    background: background,
    surface: surface,
    raised: raised,
    border: border,
    muted: muted,
    subtle: subtle,
    ink: ink,
    dyslexic: dyslexic ?? this.dyslexic,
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
      dyslexic: t < 0.5 ? dyslexic : other.dyslexic,
    );
  }
}

/// Light and dark themes shared by every screen.
abstract final class AppTheme {
  /// Bundled in `assets/fonts` (SIL Open Font License).
  static const dyslexicFont = 'OpenDyslexic';
  static const dyslexicFallback = ['Atkinson Hyperlegible', 'sans-serif'];

  static final ThemeData light = build(Brightness.light);
  static final ThemeData dark = build(Brightness.dark);

  static ThemeData build(Brightness brightness, {bool dyslexic = false}) {
    final isDark = brightness == Brightness.dark;
    final p = (isDark ? AppPalette.dark : AppPalette.light).copyWith(
      dyslexic: dyslexic,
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
      fontFamily: dyslexic ? dyslexicFont : null,
      fontFamilyFallback: dyslexic ? dyslexicFallback : null,
    );
    final text = _textTheme(base.textTheme, p, dyslexic);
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

  /// Ink for text, subtle for subheadings. With the dyslexia font on, reading
  /// text gets a relaxed 1.65 line height and wider letter spacing.
  static TextTheme _textTheme(TextTheme t, AppPalette p, bool dyslexic) {
    TextStyle? read(TextStyle? s, Color color) => s?.copyWith(
      color: color,
      height: dyslexic ? 1.65 : 1.45,
      letterSpacing: dyslexic ? 0.6 : null,
    );
    TextStyle? head(TextStyle? s, Color color, FontWeight weight) =>
        s?.copyWith(
          color: color,
          fontWeight: weight,
          height: dyslexic ? 1.4 : null,
          letterSpacing: dyslexic ? 0.4 : -0.2,
        );
    return t.copyWith(
      displaySmall: head(t.displaySmall, p.ink, FontWeight.w600),
      headlineLarge: head(t.headlineLarge, p.ink, FontWeight.w600),
      headlineMedium: head(t.headlineMedium, p.ink, FontWeight.w600),
      headlineSmall: head(t.headlineSmall, p.ink, FontWeight.w600),
      titleLarge: head(t.titleLarge, p.ink, FontWeight.w600),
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
      labelLarge: t.labelLarge?.copyWith(
        color: p.subtle,
        letterSpacing: dyslexic ? 0.5 : 0.1,
      ),
      labelMedium: t.labelMedium?.copyWith(
        color: p.muted,
        letterSpacing: dyslexic ? 0.5 : 0.2,
      ),
      labelSmall: t.labelSmall?.copyWith(
        color: p.muted,
        letterSpacing: dyslexic ? 0.5 : 0.4,
      ),
    );
  }
}
