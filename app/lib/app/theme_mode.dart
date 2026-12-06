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
  /// Inter: a modern screen font, the default. (Named `standard` so
  /// settings saved before it existed get it too.)
  standard('Inter', 'Inter'),

  /// The platform font (Segoe UI on Windows).
  system('System', null),

  /// Designed for legibility: clearly different letter shapes (I l 1, O 0).
  atkinson('Atkinson Hyperlegible', 'Atkinson Hyperlegible'),

  /// Weighted letter bottoms. Some readers find it more comfortable.
  openDyslexic('OpenDyslexic', 'OpenDyslexic');

  const ReadingFont(this.label, this.family);

  final String label;
  final String? family;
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
    this.font = ReadingFont.standard,
    this.textSize = TextSize.normal,
    this.lineSpacing = LineSpacing.normal,
    this.wideLetterSpacing = false,
    this.reduceMotion = false,
    this.sessionMinutes = 45,
    this.backgroundPatterns = true,
  });

  factory UserPrefs.fromJson(Map<String, Object?> json) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.where((v) => v.name == name).firstOrNull ?? fallback;
    const d = UserPrefs();
    final minutes = json['session_minutes'];
    return UserPrefs(
      font: pick(ReadingFont.values, json['font'], d.font),
      textSize: pick(TextSize.values, json['text_size'], d.textSize),
      lineSpacing: pick(
        LineSpacing.values,
        json['line_spacing'],
        d.lineSpacing,
      ),
      wideLetterSpacing: json['wide_letter_spacing'] == true,
      reduceMotion: json['reduce_motion'] == true,
      // Absent in settings saved before it existed: on, the default.
      backgroundPatterns: json['background_patterns'] != false,
      sessionMinutes: minutes is int && sessionLengths.contains(minutes)
          ? minutes
          : d.sessionMinutes,
    );
  }

  /// Quick session lengths offered in Settings and on Today.
  static const sessionLengths = [25, 45, 90];

  final ReadingFont font;
  final TextSize textSize;
  final LineSpacing lineSpacing;

  /// Extra space between letters (BDA style guide); helps crowded text.
  final bool wideLetterSpacing;

  /// Turns off card flips and page transitions.
  final bool reduceMotion;

  /// Default length of a session in the Today schedule.
  final int sessionMinutes;

  /// Quiet patterns and glows on large empty surfaces.
  final bool backgroundPatterns;

  /// Whether to draw them: the setting, but never with the largest text
  /// or OpenDyslexic, where a busy background hurts legibility.
  bool get showPatterns =>
      backgroundPatterns &&
      textSize != TextSize.extraLarge &&
      font != ReadingFont.openDyslexic;

  UserPrefs copyWith({
    ReadingFont? font,
    TextSize? textSize,
    LineSpacing? lineSpacing,
    bool? wideLetterSpacing,
    bool? reduceMotion,
    int? sessionMinutes,
    bool? backgroundPatterns,
  }) => UserPrefs(
    font: font ?? this.font,
    textSize: textSize ?? this.textSize,
    lineSpacing: lineSpacing ?? this.lineSpacing,
    wideLetterSpacing: wideLetterSpacing ?? this.wideLetterSpacing,
    reduceMotion: reduceMotion ?? this.reduceMotion,
    sessionMinutes: sessionMinutes ?? this.sessionMinutes,
    backgroundPatterns: backgroundPatterns ?? this.backgroundPatterns,
  );

  Map<String, Object?> toJson() => {
    'font': font.name,
    'text_size': textSize.name,
    'line_spacing': lineSpacing.name,
    'wide_letter_spacing': wideLetterSpacing,
    'reduce_motion': reduceMotion,
    'session_minutes': sessionMinutes,
    'background_patterns': backgroundPatterns,
  };

  @override
  bool operator ==(Object other) =>
      other is UserPrefs &&
      other.font == font &&
      other.textSize == textSize &&
      other.lineSpacing == lineSpacing &&
      other.wideLetterSpacing == wideLetterSpacing &&
      other.reduceMotion == reduceMotion &&
      other.sessionMinutes == sessionMinutes &&
      other.backgroundPatterns == backgroundPatterns;

  @override
  int get hashCode => Object.hash(
    font,
    textSize,
    lineSpacing,
    wideLetterSpacing,
    reduceMotion,
    sessionMinutes,
    backgroundPatterns,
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
