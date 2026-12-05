import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../db/study_preferences_repository.dart';

/// The daily study reminder settings (issue #18). [enabled] is local to this device; the time
/// is the synced `study_preferences.preferred_time` (contracts §2.15, v7) when the store has
/// the preferences, so every device reminds at the same time.
@immutable
class ReminderSettings {
  const ReminderSettings({this.enabled = true, this.hour = 18, this.minute = 0})
    : assert(hour >= 0 && hour < 24),
      assert(minute >= 0 && minute < 60);

  factory ReminderSettings.fromJson(Map<String, Object?> json) {
    int clamp(Object? v, int max, int fallback) =>
        v is num && v >= 0 && v < max ? v.toInt() : fallback;
    return ReminderSettings(
      enabled: json['enabled'] is bool ? json['enabled']! as bool : true,
      hour: clamp(json['hour'], 24, 18),
      minute: clamp(json['minute'], 60, 0),
    );
  }

  /// On by default (#79: reminders are on without asking).
  final bool enabled;
  final int hour;
  final int minute;

  ReminderSettings copyWith({bool? enabled, int? hour, int? minute}) =>
      ReminderSettings(
        enabled: enabled ?? this.enabled,
        hour: hour ?? this.hour,
        minute: minute ?? this.minute,
      );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'hour': hour,
    'minute': minute,
  };

  @override
  bool operator ==(Object other) =>
      other is ReminderSettings &&
      other.enabled == enabled &&
      other.hour == hour &&
      other.minute == minute;

  @override
  int get hashCode => Object.hash(enabled, hour, minute);

  @override
  String toString() =>
      'ReminderSettings($enabled, ${hour.toString().padLeft(2, '0')}:'
      '${minute.toString().padLeft(2, '0')})';
}

/// Keeps [ReminderSettings] in a small JSON file in the app's data folder. With [preferences]
/// the time is read from and saved to the synced study preferences instead (#174); the file
/// keeps on/off, and its time is only a fallback for devices that never saved one there.
class ReminderSettingsStore {
  ReminderSettingsStore({
    Future<Directory> Function()? directory,
    this._preferences,
  }) : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  final StudyPreferencesRepository? _preferences;
  bool _timeMigrated = false;
  final _changes = StreamController<ReminderSettings>.broadcast();
  ReminderSettings? _current;

  Future<File> get _file async => File(
    '${(await _directory()).path}${Platform.pathSeparator}reminders.json',
  );

  /// The saved settings, or the defaults.
  Future<ReminderSettings> load() async {
    final local = await _loadLocal();
    final preferences = _preferences;
    if (preferences == null) return local;
    try {
      var prefs = await preferences.load();
      // A time chosen on this device before v7: share it once, unless one is already synced.
      if (prefs.preferredTime == null &&
          !_timeMigrated &&
          (local.hour, local.minute) != (18, 0)) {
        _timeMigrated = true;
        prefs = prefs.copyWith(
          preferredTime: TimeOfDayValue(local.hour, local.minute),
        );
        await preferences.save(prefs);
      }
      final time =
          prefs.preferredTime ?? TimeOfDayValue(local.hour, local.minute);
      return local.copyWith(hour: time.hour, minute: time.minute);
    } catch (e) {
      debugPrint('Reminders: study preferences unreadable: $e');
      return local;
    }
  }

  /// The settings in this device's file, or the defaults.
  Future<ReminderSettings> _loadLocal() async {
    if (_current != null) return _current!;
    var loaded = const ReminderSettings();
    try {
      final file = await _file;
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json is Map) loaded = ReminderSettings.fromJson(json.cast());
      }
    } catch (e) {
      debugPrint('Reminders: settings unreadable, using defaults: $e');
    }
    // A save made while the file was being read is newer: keep it (#161).
    return _current ??= loaded;
  }

  Future<void> save(ReminderSettings settings) async {
    _current = settings;
    final file = await _file;
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(settings.toJson()));
    final preferences = _preferences;
    if (preferences != null) {
      _timeMigrated = true;
      final prefs = await preferences.load();
      final time = TimeOfDayValue(settings.hour, settings.minute);
      if (prefs.reminderTime != time || prefs.preferredTime == null) {
        await preferences.save(prefs.copyWith(preferredTime: time));
      }
    }
    if (!_changes.isClosed) _changes.add(settings);
  }

  /// The settings now and after every [save], and (with preferences) after every change of
  /// the synced time, also from another device. Listens for changes before reading the
  /// current value, so a change made right after subscribing is never missed.
  Stream<ReminderSettings> watch() {
    final subs = <StreamSubscription<Object?>>[];
    late final StreamController<ReminderSettings> controller;
    var chain = Future<void>.value();
    void emitCurrent() => chain = chain.then((_) async {
      final s = await load();
      if (!controller.isClosed) controller.add(s);
    });
    controller = StreamController(
      onListen: () {
        subs.add(_changes.stream.listen((_) => emitCurrent()));
        final preferences = _preferences;
        if (preferences != null) {
          // Emits the current preferences first, which also gives the first value.
          subs.add(preferences.watch().skip(1).listen((_) => emitCurrent()));
        }
        emitCurrent();
      },
      onCancel: () async {
        for (final sub in subs) {
          await sub.cancel();
        }
      },
    );
    return controller.stream;
  }

  Future<void> dispose() => _changes.close();
}

final reminderSettingsStoreProvider = Provider<ReminderSettingsStore>((ref) {
  final store = ReminderSettingsStore(
    preferences: ref.watch(studyPreferencesRepositoryProvider),
  );
  ref.onDispose(store.dispose);
  return store;
});

/// For the Settings screen: `ref.watch(reminderSettingsProvider)`, and save with
/// `ref.read(reminderSettingsStoreProvider).save(settings.copyWith(...))`.
final reminderSettingsProvider = StreamProvider<ReminderSettings>(
  (ref) => ref.watch(reminderSettingsStoreProvider).watch(),
);
