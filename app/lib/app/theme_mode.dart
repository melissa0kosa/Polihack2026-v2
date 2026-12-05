import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Light, dark or follow the system. Saved on this device.
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

/// Whether the dyslexia-friendly reading font is on. Saved on this device.
final dyslexiaFontProvider = NotifierProvider<DyslexiaFontNotifier, bool>(
  DyslexiaFontNotifier.new,
);

const _themeKey = 'appearance.theme_mode';
const _dyslexiaKey = 'appearance.dyslexia_font';

/// Null where no preferences store exists (e.g. widget tests): the choice
/// then lasts only for this run.
Future<SharedPreferences?> _prefs() async {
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
    final saved = (await _prefs())?.getString(_themeKey);
    final mode = ThemeMode.values.where((m) => m.name == saved).firstOrNull;
    if (mode != null && !_changed && ref.mounted) state = mode;
  }

  void set(ThemeMode mode) {
    _changed = true;
    state = mode;
    _prefs().then((p) async => await p?.setString(_themeKey, mode.name));
  }
}

class DyslexiaFontNotifier extends Notifier<bool> {
  bool _changed = false;

  @override
  bool build() {
    _load();
    return false;
  }

  Future<void> _load() async {
    final saved = (await _prefs())?.getBool(_dyslexiaKey);
    if (saved != null && !_changed && ref.mounted) state = saved;
  }

  void set(bool on) {
    _changed = true;
    state = on;
    _prefs().then((p) async => await p?.setBool(_dyslexiaKey, on));
  }
}
