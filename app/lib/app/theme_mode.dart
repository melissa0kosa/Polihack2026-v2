import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Light, dark or follow the system. Saved on this device.
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

/// Reading and study preferences from Settings. Saved on this device.
final userPrefsProvider = NotifierProvider<UserPrefsNotifier, UserPrefs>(
  UserPrefsNotifier.new,
);

/// Typeface for the whole app.
enum ReadingFont {
  /// The platform font (Segoe UI on Windows).
  standard('Standard', null),

  /// Designed for legibility: clearly different letter shapes (I l 1, O 0).
  atkinson('Atkinson Hyperlegible', 'Atkinson Hyperlegible'),

  /// Weighted letter bottoms. Some readers find it more comfortable.
  openDyslexic('OpenDyslexic', 'OpenDyslexic');

  const ReadingFont(this.label, this.family);

  final String label;
  final String? family;
}

/// Colour palette for the whole app, light and dark.
enum ColorPalette {
  neutral('Cream & slate'),
  coastal('Coastal blue'),
  rose('Rose');

  const ColorPalette(this.label);

  final String label;
}

enum TextSize {
  small('S', 0.9),
  normal('M', 1.0),
  large('L', 1.15),
  extraLarge('XL', 1.3);

  const TextSize(this.label, this.scale);

  final String label;
  final double scale;
}

enum LineSpacing {
  compact('Compact', 1.3),
  normal('Normal', 1.5),
  relaxed('Relaxed', 1.8);

  const LineSpacing(this.label, this.height);

  final String label;

  /// Line height for reading text (body styles).
  final double height;
}

/// Everything a user can tune in Settings, besides the theme.
@immutable
class UserPrefs {
  const UserPrefs({
    this.palette = ColorPalette.neutral,
    this.font = ReadingFont.standard,
    this.textSize = TextSize.normal,
    this.lineSpacing = LineSpacing.normal,
    this.wideLetterSpacing = false,
    this.reduceMotion = false,
    this.sessionMinutes = 45,
  });

  factory UserPrefs.fromJson(Map<String, Object?> json) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.where((v) => v.name == name).firstOrNull ?? fallback;
    const d = UserPrefs();
    final minutes = json['session_minutes'];
    return UserPrefs(
      palette: pick(ColorPalette.values, json['palette'], d.palette),
      font: pick(ReadingFont.values, json['font'], d.font),
      textSize: pick(TextSize.values, json['text_size'], d.textSize),
      lineSpacing: pick(
        LineSpacing.values,
        json['line_spacing'],
        d.lineSpacing,
      ),
      wideLetterSpacing: json['wide_letter_spacing'] == true,
      reduceMotion: json['reduce_motion'] == true,
      sessionMinutes: minutes is int && sessionLengths.contains(minutes)
          ? minutes
          : d.sessionMinutes,
    );
  }

  /// Quick session lengths offered in Settings and on Today.
  static const sessionLengths = [25, 45, 90];

  final ColorPalette palette;
  final ReadingFont font;
  final TextSize textSize;
  final LineSpacing lineSpacing;

  /// Extra space between letters (BDA style guide); helps crowded text.
  final bool wideLetterSpacing;

  /// Turns off card flips and page transitions.
  final bool reduceMotion;

  /// Default length of a session in the Today schedule.
  final int sessionMinutes;

  UserPrefs copyWith({
    ColorPalette? palette,
    ReadingFont? font,
    TextSize? textSize,
    LineSpacing? lineSpacing,
    bool? wideLetterSpacing,
    bool? reduceMotion,
    int? sessionMinutes,
  }) => UserPrefs(
    palette: palette ?? this.palette,
    font: font ?? this.font,
    textSize: textSize ?? this.textSize,
    lineSpacing: lineSpacing ?? this.lineSpacing,
    wideLetterSpacing: wideLetterSpacing ?? this.wideLetterSpacing,
    reduceMotion: reduceMotion ?? this.reduceMotion,
    sessionMinutes: sessionMinutes ?? this.sessionMinutes,
  );

  Map<String, Object?> toJson() => {
    'palette': palette.name,
    'font': font.name,
    'text_size': textSize.name,
    'line_spacing': lineSpacing.name,
    'wide_letter_spacing': wideLetterSpacing,
    'reduce_motion': reduceMotion,
    'session_minutes': sessionMinutes,
  };

  @override
  bool operator ==(Object other) =>
      other is UserPrefs &&
      other.palette == palette &&
      other.font == font &&
      other.textSize == textSize &&
      other.lineSpacing == lineSpacing &&
      other.wideLetterSpacing == wideLetterSpacing &&
      other.reduceMotion == reduceMotion &&
      other.sessionMinutes == sessionMinutes;

  @override
  int get hashCode => Object.hash(
    palette,
    font,
    textSize,
    lineSpacing,
    wideLetterSpacing,
    reduceMotion,
    sessionMinutes,
  );
}

const _themeKey = 'appearance.theme_mode';
const _prefsKey = 'appearance.user_prefs';

/// Null where no preferences store exists (e.g. widget tests): choices then
/// last only for this run.
Future<SharedPreferences?> _store() async {
  try {
    return await SharedPreferences.getInstance();
  } catch (_) {
    return null;
  }
}

class ThemeModeNotifier extends Notifier<ThemeMode> {
  bool _changed = false;

  @override
  ThemeMode build() {
    _load();
    return ThemeMode.system;
  }

  Future<void> _load() async {
    final saved = (await _store())?.getString(_themeKey);
    final mode = ThemeMode.values.where((m) => m.name == saved).firstOrNull;
    if (mode != null && !_changed && ref.mounted) state = mode;
  }

  void set(ThemeMode mode) {
    _changed = true;
    state = mode;
    _store().then((s) async => await s?.setString(_themeKey, mode.name));
  }
}

class UserPrefsNotifier extends Notifier<UserPrefs> {
  bool _changed = false;

  @override
  UserPrefs build() {
    _load();
    return const UserPrefs();
  }

  Future<void> _load() async {
    final raw = (await _store())?.getString(_prefsKey);
    if (raw == null || _changed || !ref.mounted) return;
    try {
      final json = jsonDecode(raw);
      if (json is Map<String, Object?>) state = UserPrefs.fromJson(json);
    } on FormatException {
      // Corrupt value: keep the defaults.
    }
  }

  void update(UserPrefs Function(UserPrefs) change) {
    _changed = true;
    state = change(state);
    final json = jsonEncode(state.toJson());
    _store().then((s) async => await s?.setString(_prefsKey, json));
  }

  void reset() => update((_) => const UserPrefs());
}
