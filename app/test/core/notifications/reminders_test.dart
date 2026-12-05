import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_preferences_repository.dart';
import 'package:study_app/core/notifications/reminder_settings.dart';
import 'package:study_app/core/notifications/reminders.dart';

class FakeNotifier implements ReminderNotifier {
  bool available = true;
  final scheduled = <int, (DateTime, ReminderContent)>{};
  int cancels = 0;

  @override
  Future<bool> initialize() async => available;

  @override
  Future<void> schedule(int id, DateTime at, ReminderContent content) async =>
      scheduled[id] = (at, content);

  @override
  Future<void> cancelAll() async {
    cancels++;
    scheduled.clear();
  }
}

void main() {
  group('reminder text', () {
    test('tasks, time and cards', () {
      expect(
        reminderFor(taskCount: 3, taskMinutes: 75, dueCards: 12).toString(),
        'Time to study / Today: 3 tasks · 1 h 15 min · 12 cards due',
      );
      expect(
        reminderFor(taskCount: 1, taskMinutes: 45, dueCards: 1)!.body,
        'Today: 1 task · 45 min · 1 card due',
      );
      expect(
        reminderFor(taskCount: 0, taskMinutes: 0, dueCards: 4)!.body,
        'Today: 4 cards due',
      );
      expect(
        reminderFor(taskCount: 2, taskMinutes: 120, dueCards: 0)!.body,
        'Today: 2 tasks · 2 h',
      );
    });

    test('nothing to do: no reminder', () {
      expect(reminderFor(taskCount: 0, taskMinutes: 0, dueCards: 0), isNull);
    });
  });

  group('settings', () {
    late Directory dir;
    late ReminderSettingsStore store;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('reminders');
      store = ReminderSettingsStore(directory: () async => dir);
    });
    tearDown(() async {
      await store.dispose();
      dir.deleteSync(recursive: true);
    });

    test('defaults: on at 18:00', () async {
      expect(
        await store.load(),
        const ReminderSettings(enabled: true, hour: 18, minute: 0),
      );
    });

    test('saved settings survive a restart', () async {
      await store.save(
        const ReminderSettings(enabled: false, hour: 7, minute: 30),
      );
      final again = ReminderSettingsStore(directory: () async => dir);
      addTearDown(again.dispose);
      expect(
        await again.load(),
        const ReminderSettings(enabled: false, hour: 7, minute: 30),
      );
    });

    test('a corrupt or out-of-range file falls back to defaults', () async {
      File('${dir.path}/reminders.json').writeAsStringSync('{oops');
      expect(await store.load(), const ReminderSettings());
      File('${dir.path}/reminders.json')
          .writeAsStringSync('{"enabled": false, "hour": 99, "minute": -1}');
      final again = ReminderSettingsStore(directory: () async => dir);
      addTearDown(again.dispose);
      expect(await again.load(), const ReminderSettings(enabled: false));
    });

    test('a save during the first load wins over the file (#161)', () async {
      File('${dir.path}/reminders.json')
          .writeAsStringSync('{"enabled": true, "hour": 18, "minute": 0}');
      // The save is held up until the load has read the old file.
      final saveMayWrite = Completer<void>();
      var calls = 0;
      final racing = ReminderSettingsStore(
        directory: () async {
          if (++calls == 2) await saveMayWrite.future;
          return dir;
        },
      );
      addTearDown(racing.dispose);
      final loading = racing.load();
      final saving = racing.save(const ReminderSettings(enabled: false));
      await loading;
      saveMayWrite.complete();
      await saving;
      expect(await racing.load(), const ReminderSettings(enabled: false));
    });

    test('watch emits the current settings, then every save', () async {
      final events = <ReminderSettings>[];
      final sub = store.watch().listen(events.add);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await store.save(const ReminderSettings(hour: 9));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sub.cancel();
      expect(events.map((s) => s.hour), [18, 9]);
    });
  });

  group('scheduler', () {
    late AppDatabase db;
    late Directory dir;
    late ReminderSettingsStore settings;
    late FakeNotifier notifier;
    late DateTime now;
    late ReminderScheduler scheduler;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      dir = Directory.systemTemp.createTempSync('reminders');
      settings = ReminderSettingsStore(directory: () async => dir);
      notifier = FakeNotifier();
      now = DateTime(2026, 12, 7, 9); // Monday morning
      scheduler = ReminderScheduler(
        db,
        settings,
        notifier,
        debounce: const Duration(milliseconds: 30),
        clock: () => now,
      );
      await db
          .into(db.studyPlans)
          .insert(
            StudyPlansCompanion.insert(
              id: 'p1',
              courseId: 'c1',
              examDate: Value('2026-12-20'),
              hoursPerDay: '{}',
              startDate: '2026-12-07',
              fits: true,
              requiredHoursPerDay: 1,
              generatedAt: DateTime.utc(2026, 12, 7),
            ),
          );
    });

    tearDown(() async {
      await scheduler.dispose();
      await settings.dispose();
      await db.close();
      dir.deleteSync(recursive: true);
    });

    Future<void> task(
      String id,
      String date,
      int minutes, {
      bool done = false,
      String plan = 'p1',
    }) => db
        .into(db.studyTasks)
        .insert(
          StudyTasksCompanion.insert(
            id: id,
            planId: plan,
            date: date,
            phase: 'learn',
            type: 'learn_lecture',
            estimatedMinutes: minutes,
            doneAt: Value(done ? DateTime.utc(2026, 12, 7) : null),
          ),
        );

    Future<void> card(String id, DateTime due) async {
      await db
          .into(db.flashcards)
          .insert(
            FlashcardsCompanion.insert(
              id: id,
              lectureId: 'l1',
              courseId: 'c1',
              front: 'Q',
              back: 'A',
              bloomLevel: 'remember',
            ),
          );
      await db
          .into(db.cardStates)
          .insert(
            CardStatesCompanion.insert(
              cardId: id,
              state: 'review',
              due: due.toUtc(),
            ),
          );
    }

    /// Lets change events arrive, then waits until the scheduler is done (no fixed timing, so
    /// a slow CI runner cannot make it flaky).
    Future<void> settle() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await scheduler.idle;
    }

    test('one reminder per day with that day\'s plan, at the chosen time', () async {
      await task('t1', '2026-12-07', 45);
      await task('t2', '2026-12-07', 30);
      await task('t3', '2026-12-07', 60, done: true);
      await task('t4', '2026-12-08', 60);
      await card('due-today', DateTime(2026, 12, 7, 12));
      await card('due-wed', DateTime(2026, 12, 9, 8));

      await scheduler.start();
      final byId = notifier.scheduled;
      // Cards stay due until reviewed, so they are in every later reminder too.
      expect(
        byId.keys,
        unorderedEquals([for (var i = 0; i < 7; i++) 18000 + i]),
      );
      expect(byId[18000]!.$1, DateTime(2026, 12, 7, 18));
      expect(byId[18000]!.$2.body, 'Today: 2 tasks · 1 h 15 min · 1 card due');
      expect(byId[18001]!.$2.body, 'Today: 1 task · 1 h · 1 card due');
      expect(byId[18002]!.$2.body, 'Today: 2 cards due');
      expect(byId[18006]!.$2.body, 'Today: 2 cards due');
    });

    test('nothing planned and no cards: nothing scheduled', () async {
      await scheduler.start();
      expect(notifier.scheduled, isEmpty);
      expect(scheduler.scheduled, isEmpty);
    });

    test('after the reminder time, today is skipped', () async {
      now = DateTime(2026, 12, 7, 19);
      await task('t1', '2026-12-07', 30);
      await task('t2', '2026-12-08', 30);
      await scheduler.start();
      expect(notifier.scheduled.keys, [18001]);
    });

    test('only the next 7 days are scheduled', () async {
      for (var d = 7; d < 20; d++) {
        await task('t$d', '2026-12-${d.toString().padLeft(2, '0')}', 30);
      }
      await scheduler.start();
      expect(notifier.scheduled, hasLength(7));
      expect(notifier.scheduled[18006]!.$1, DateTime(2026, 12, 13, 18));
    });

    test('finishing today\'s tasks removes today\'s reminder', () async {
      await task('t1', '2026-12-07', 30);
      await scheduler.start();
      expect(notifier.scheduled.keys, [18000]);

      await (db.update(db.studyTasks)..where((t) => t.id.equals('t1'))).write(
        StudyTasksCompanion(doneAt: Value(DateTime.utc(2026, 12, 7, 10))),
      );
      await settle();
      expect(notifier.scheduled, isEmpty);
    });

    test('a new plan task is picked up', () async {
      await scheduler.start();
      await task('t1', '2026-12-08', 30);
      await settle();
      expect(notifier.scheduled.keys, [18001]);
    });

    test(
      'turning reminders off cancels them; changing the time moves them',
      () async {
        await task('t1', '2026-12-07', 30);
        await scheduler.start();
        await settings.save(const ReminderSettings(enabled: false));
        await settle();
        expect(notifier.scheduled, isEmpty);

        await settings.save(const ReminderSettings(hour: 20, minute: 15));
        await settle();
        expect(notifier.scheduled[18000]!.$1, DateTime(2026, 12, 7, 20, 15));
      },
    );

    test('tasks of deleted plans and deleted tasks do not count', () async {
      await db
          .into(db.studyPlans)
          .insert(
            StudyPlansCompanion.insert(
              id: 'old',
              courseId: 'c2',
              examDate: Value('2026-12-20'),
              hoursPerDay: '{}',
              startDate: '2026-12-01',
              fits: true,
              requiredHoursPerDay: 1,
              generatedAt: DateTime.utc(2026, 12, 1),
              deletedAt: Value(DateTime.utc(2026, 12, 2)),
            ),
          );
      await task('t-old', '2026-12-07', 30, plan: 'old');
      await task('t-live', '2026-12-07', 20);
      await (db.update(
        db.studyTasks,
      )..where((t) => t.id.equals('t-live'))).write(
        StudyTasksCompanion(deletedAt: Value(DateTime.utc(2026, 12, 7))),
      );
      await scheduler.start();
      expect(notifier.scheduled, isEmpty);
    });

    test('no notification support: does nothing, never throws', () async {
      notifier.available = false;
      await task('t1', '2026-12-07', 30);
      await scheduler.start();
      await scheduler.reschedule();
      expect(notifier.scheduled, isEmpty);
      expect(notifier.cancels, 0);
    });
  });

  group('time from the synced study preferences (#174)', () {
    late AppDatabase db;
    late Directory dir;
    late StudyPreferencesRepository prefs;
    late ReminderSettingsStore store;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      dir = Directory.systemTemp.createTempSync('reminders');
      prefs = StudyPreferencesRepository(db);
      store = ReminderSettingsStore(
        directory: () async => dir,
        preferences: prefs,
      );
    });
    tearDown(() async {
      await store.dispose();
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('nothing saved anywhere: 18:00 and no preferences row', () async {
      expect(await store.load(), const ReminderSettings());
      expect(await db.select(db.studyPreferences).get(), isEmpty);
    });

    test('saving in Settings stores the time in the preferences; on/off stays local', () async {
      await store.save(
        const ReminderSettings(enabled: false, hour: 7, minute: 30),
      );
      final row = await db.select(db.studyPreferences).getSingle();
      expect(row.preferredTime, '07:30');
      expect(row.dirty, isTrue);
      expect(
        (await prefs.load()).aiAdvice,
        isFalse,
        reason: 'other fields untouched',
      );
      expect(
        await store.load(),
        const ReminderSettings(enabled: false, hour: 7, minute: 30),
      );
    });

    test('a time chosen on this device before v7 is shared once', () async {
      File('${dir.path}${Platform.pathSeparator}reminders.json')
          .writeAsStringSync('{"enabled":true,"hour":6,"minute":45}');
      expect((await store.load()).hour, 6);
      expect((await prefs.load()).preferredTime, const TimeOfDayValue(6, 45));
    });

    test('a synced time wins over this device\'s file', () async {
      File('${dir.path}${Platform.pathSeparator}reminders.json')
          .writeAsStringSync('{"enabled":true,"hour":6,"minute":45}');
      await prefs.save(
        const StudyPreferences(preferredTime: TimeOfDayValue(20, 15)),
      );
      final s = await store.load();
      expect((s.hour, s.minute), (20, 15));
      expect((await prefs.load()).preferredTime, const TimeOfDayValue(20, 15));
    });

    test(
      'a time changed on another device reaches watch and the scheduler',
      () async {
        final notifier = FakeNotifier();
        final scheduler = ReminderScheduler(
          db,
          store,
          notifier,
          debounce: const Duration(milliseconds: 30),
          clock: () => DateTime(2026, 12, 7, 9),
        );
        addTearDown(scheduler.dispose);
        await db
            .into(db.studyPlans)
            .insert(
              StudyPlansCompanion.insert(
                id: 'p1',
                courseId: 'c1',
                examDate: const Value('2026-12-20'),
                hoursPerDay: '{}',
                startDate: '2026-12-07',
                fits: true,
                requiredHoursPerDay: 1,
                generatedAt: DateTime.utc(2026, 12, 7),
              ),
            );
        await db
            .into(db.studyTasks)
            .insert(
              StudyTasksCompanion.insert(
                id: 't1',
                planId: 'p1',
                date: '2026-12-07',
                phase: 'learn',
                type: 'learn_lecture',
                estimatedMinutes: 30,
              ),
            );
        final hours = <int>[];
        final sub = store.watch().listen((s) => hours.add(s.hour));
        addTearDown(sub.cancel);

        await scheduler.start();
        expect(notifier.scheduled[18000]!.$1, DateTime(2026, 12, 7, 18));

        // As sync stores a row pulled from the server.
        await db
            .into(db.studyPreferences)
            .insert(
              StudyPreferencesCompanion.insert(
                id: 'from-other-pc',
                preferredTime: const Value('21:00'),
              ),
            );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await scheduler.idle;
        expect(notifier.scheduled[18000]!.$1, DateTime(2026, 12, 7, 21));
        expect(hours, containsAllInOrder([18, 21]));
      },
    );
  });
}
