import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../db/database.dart';
import '../planner/planner.dart';
import 'reminder_settings.dart';

/// What a day's reminder says.
class ReminderContent {
  const ReminderContent(this.title, this.body);

  final String title;
  final String body;

  @override
  String toString() => '$title / $body';
}

/// The reminder text for a day, or null when there is nothing to do.
ReminderContent? reminderFor({
  required int taskCount,
  required int taskMinutes,
  required int dueCards,
}) {
  if (taskCount <= 0 && dueCards <= 0) return null;
  final parts = <String>[
    if (taskCount > 0) '$taskCount ${taskCount == 1 ? 'task' : 'tasks'}',
    if (taskCount > 0 && taskMinutes > 0) formatMinutes(taskMinutes),
    if (dueCards > 0) '$dueCards ${dueCards == 1 ? 'card' : 'cards'} due',
  ];
  return ReminderContent('Time to study', 'Today: ${parts.join(' · ')}');
}

/// `45 min`, `1 h`, `1 h 15 min`.
String formatMinutes(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

/// The notification system, behind an interface for tests.
abstract interface class ReminderNotifier {
  Future<bool> initialize();

  /// Schedules a notification at [at] that the OS shows even if the app is closed.
  Future<void> schedule(int id, DateTime at, ReminderContent content);

  /// Removes every scheduled and shown reminder of this app.
  Future<void> cancelAll();
}

/// `flutter_local_notifications`: Windows scheduled toasts, macOS and Linux notifications.
class LocalReminderNotifier implements ReminderNotifier {
  LocalReminderNotifier([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  static const _details = NotificationDetails(
    windows: WindowsNotificationDetails(),
    macOS: DarwinNotificationDetails(),
    linux: LinuxNotificationDetails(),
  );

  @override
  Future<bool> initialize() async {
    final ok = await _plugin.initialize(
      settings: const InitializationSettings(
        windows: WindowsInitializationSettings(
          appName: 'Study App',
          appUserModelId: 'Polihack.StudyApp.Desktop.1',
          guid: '8f3c2b1e-4d5a-4e6f-9a7b-1c2d3e4f5a6b',
        ),
        macOS: DarwinInitializationSettings(),
        linux: LinuxInitializationSettings(defaultActionName: 'Open'),
      ),
    );
    return ok ?? false;
  }

  @override
  Future<void> schedule(int id, DateTime at, ReminderContent content) =>
      _plugin.zonedSchedule(
        id: id,
        scheduledDate: tz.TZDateTime.from(at, tz.UTC),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: content.title,
        body: content.body,
      );

  @override
  Future<void> cancelAll() => _plugin.cancelAll();
}

/// Daily study reminders (issue #18).
///
/// The OS shows scheduled notifications even when the app is closed, but Windows cannot repeat
/// one daily, so the next [days] days are scheduled one by one, each with that day's plan.
/// They are rescheduled at start and whenever the plan, the cards or the settings change, so
/// finishing today's tasks also takes today's reminder away.
class ReminderScheduler {
  ReminderScheduler(
    this._db,
    this._settings,
    this._notifier, {
    this.days = 7,
    this.debounce = const Duration(seconds: 3),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final ReminderSettingsStore _settings;
  final ReminderNotifier _notifier;
  final DateTime Function() _clock;
  final int days;
  final Duration debounce;

  /// Ids of reminders, one per day ahead.
  static const firstId = 18000;

  StreamSubscription<void>? _tableSub;
  StreamSubscription<ReminderSettings>? _settingsSub;
  Timer? _debounceTimer;
  Future<void> _running = Future.value();
  bool _ready = false;
  bool _disposed = false;

  /// The reminders scheduled by the last run, for tests and diagnostics.
  List<(DateTime, ReminderContent)> scheduled = const [];

  Future<void> start() async {
    try {
      _ready = await _notifier.initialize();
    } catch (e) {
      debugPrint('Reminders: notifications unavailable: $e');
      _ready = false;
    }
    if (!_ready || _disposed) return;
    _tableSub = _db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            _db.studyTasks,
            _db.studyPlans,
            _db.cardStates,
            _db.flashcards,
          ]),
        )
        .listen((_) => _scheduleSoon());
    _settingsSub = _settings.watch().listen((_) => _scheduleSoon());
    await reschedule();
  }

  Future<void> dispose() async {
    _disposed = true;
    _debounceTimer?.cancel();
    await _tableSub?.cancel();
    await _settingsSub?.cancel();
  }

  /// Resolves once no reschedule is waiting or running (for tests: no fixed sleeps).
  @visibleForTesting
  Future<void> get idle async {
    while (true) {
      if (_debounceTimer?.isActive ?? false) {
        await Future<void>.delayed(debounce);
        continue;
      }
      final running = _running;
      await running;
      if (identical(running, _running) &&
          !(_debounceTimer?.isActive ?? false)) {
        return;
      }
    }
  }

  void _scheduleSoon() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () => unawaited(reschedule()));
  }

  /// Recomputes and replaces the scheduled reminders. Never throws.
  Future<void> reschedule() => _running = _running.then((_) async {
    if (!_ready || _disposed) return;
    try {
      final settings = await _settings.load();
      await _notifier.cancelAll();
      final next = <(DateTime, ReminderContent)>[];
      if (settings.enabled) {
        final now = _clock();
        final today = CalendarDate.of(now);
        for (var i = 0; i < days; i++) {
          final date = today.addDays(i);
          final at = DateTime(
            date.year,
            date.month,
            date.day,
            settings.hour,
            settings.minute,
          );
          if (!at.isAfter(now)) continue;
          final content = await _contentFor(date);
          if (content == null) continue;
          await _notifier.schedule(firstId + i, at, content);
          next.add((at, content));
        }
      }
      scheduled = List.unmodifiable(next);
    } catch (e, s) {
      debugPrint('Reminders: scheduling failed: $e\n$s');
    }
  });

  Future<ReminderContent?> _contentFor(CalendarDate date) async {
    final tasks = await _db
        .customSelect(
          'SELECT COUNT(*) AS n, COALESCE(SUM(t.estimated_minutes), 0) AS m '
          'FROM study_tasks t JOIN study_plans p ON p.id = t.plan_id '
          'WHERE t.date = ? AND t.done_at IS NULL AND t.deleted_at IS NULL '
          'AND p.deleted_at IS NULL',
          variables: [Variable.withString(date.toString())],
          readsFrom: {_db.studyTasks, _db.studyPlans},
        )
        .getSingle();

    final endOfDay = DateTime(date.year, date.month, date.day + 1).toUtc();
    final count = _db.cardStates.cardId.count();
    final cards =
        await (_db.selectOnly(_db.cardStates).join([
                innerJoin(
                  _db.flashcards,
                  _db.flashcards.id.equalsExp(_db.cardStates.cardId),
                  useColumns: false,
                ),
              ])
              ..addColumns([count])
              ..where(
                _db.flashcards.deletedAt.isNull() &
                    _db.cardStates.deletedAt.isNull() &
                    _db.cardStates.due.isSmallerThanValue(endOfDay),
              ))
            .getSingle();

    return reminderFor(
      taskCount: tasks.read<int>('n'),
      taskMinutes: tasks.read<int>('m'),
      dueCards: cards.read(count) ?? 0,
    );
  }
}

/// Daily reminders, started when first read. Read it at app start (desktop only).
final reminderSchedulerProvider = Provider<ReminderScheduler?>((ref) {
  if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
    return null;
  }
  final scheduler = ReminderScheduler(
    ref.watch(appDatabaseProvider),
    ref.watch(reminderSettingsStoreProvider),
    LocalReminderNotifier(),
  );
  unawaited(scheduler.start());
  ref.onDispose(scheduler.dispose);
  return scheduler;
});
