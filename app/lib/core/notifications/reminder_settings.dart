import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// The daily study reminder settings (issue #18). Local to this device, never synced.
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

/// Keeps [ReminderSettings] in a small JSON file in the app's data folder.
class ReminderSettingsStore {
  ReminderSettingsStore({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  final _changes = StreamController<ReminderSettings>.broadcast();
  ReminderSettings? _current;

  Future<File> get _file async => File(
    '${(await _directory()).path}${Platform.pathSeparator}reminders.json',
  );

  /// The saved settings, or the defaults.
  Future<ReminderSettings> load() async {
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
    if (!_changes.isClosed) _changes.add(settings);
  }

  /// The settings now and after every [save]. Listens for saves before reading the current
  /// value, so a save made right after subscribing is never missed.
  Stream<ReminderSettings> watch() {
    StreamSubscription<ReminderSettings>? sub;
    late final StreamController<ReminderSettings> controller;
    controller = StreamController(
      onListen: () {
        sub = _changes.stream.listen(controller.add);
        load().then((s) {
          if (!controller.isClosed) controller.add(s);
        });
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  Future<void> dispose() => _changes.close();
}

final reminderSettingsStoreProvider = Provider<ReminderSettingsStore>((ref) {
  final store = ReminderSettingsStore();
  ref.onDispose(store.dispose);
  return store;
});

/// For the Settings screen: `ref.watch(reminderSettingsProvider)`, and save with
/// `ref.read(reminderSettingsStoreProvider).save(settings.copyWith(...))`.
final reminderSettingsProvider = StreamProvider<ReminderSettings>(
  (ref) => ref.watch(reminderSettingsStoreProvider).watch(),
);
