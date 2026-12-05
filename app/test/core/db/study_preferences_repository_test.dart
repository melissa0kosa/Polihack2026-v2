import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_preferences_repository.dart';

void main() {
  late AppDatabase db;
  late StudyPreferencesRepository repo;
  var now = DateTime.utc(2026, 12, 7, 10);

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 12, 7, 10);
    repo = StudyPreferencesRepository(db, clock: () => now, random: Random(1));
  });
  tearDown(() => db.close());

  test('no row: all defaults, and nothing is written by reading', () async {
    final p = await repo.load();
    expect(p, const StudyPreferences());
    expect(p.sessionMinutes, 45);
    expect(p.breakMinutes, 10);
    expect(p.restDays, isEmpty);
    expect(p.reminderTime, const TimeOfDayValue(18, 0));
    expect(p.taskOrder, TaskOrder.courseOrder);
    expect(p.mix, StudyMix.balanced);
    expect(p.adaptToActivity, isTrue);
    expect(p.aiAdvice, isFalse);
    expect(await db.select(db.studyPreferences).get(), isEmpty);
  });

  test('the first save creates one dirty row in contract format', () async {
    await repo.save(
      const StudyPreferences().copyWith(
        sessionMinutes: 30,
        restDays: {DateTime.sunday, DateTime.saturday},
        preferredTime: const TimeOfDayValue(7, 5),
        taskOrder: TaskOrder.hardestFirst,
        mix: StudyMix.moreQuizzes,
        aiAdvice: true,
      ),
    );
    final row = await db.select(db.studyPreferences).getSingle();
    expect(row.dirty, isTrue);
    expect(row.updatedAt, now);
    expect(
      row.restDays,
      '["sat","sun"]',
      reason: 'weekday order, contract keys',
    );
    expect(row.preferredTime, '07:05');
    expect(row.taskOrder, 'hardest_first');
    expect(row.mix, 'more_quizzes');
    expect(row.id, matches(RegExp(r'^[0-9a-f-]{36}$')));

    final p = await repo.load();
    expect(p.restDays, {DateTime.saturday, DateTime.sunday});
    expect(p.isRestDay(DateTime.sunday), isTrue);
    expect(p.reminderTime.value, '07:05');
  });

  test(
    'later saves update the same row; unchanged saves write nothing',
    () async {
      await repo.save(const StudyPreferences(breakMinutes: 5));
      final id = (await db.select(db.studyPreferences).getSingle()).id;
      await db
          .update(db.studyPreferences)
          .write(const StudyPreferencesCompanion(dirty: Value(false)));

      now = now.add(const Duration(hours: 1));
      await repo.save(const StudyPreferences(breakMinutes: 5));
      var row = await db.select(db.studyPreferences).getSingle();
      expect(row.dirty, isFalse, reason: 'nothing changed');

      await repo.save(const StudyPreferences(breakMinutes: 15));
      row = await db.select(db.studyPreferences).getSingle();
      expect(row.id, id);
      expect(row.breakMinutes, 15);
      expect(row.dirty, isTrue);
      expect(row.updatedAt, now);
    },
  );

  test('values outside the contract ranges are brought within them', () async {
    await repo.save(
      const StudyPreferences(
        sessionMinutes: 47,
        breakMinutes: 90,
        restDays: {0, 3, 9},
      ),
    );
    final p = await repo.load();
    expect(p.sessionMinutes, 45);
    expect(p.breakMinutes, 30);
    expect(p.restDays, {DateTime.wednesday});

    await repo.save(const StudyPreferences(sessionMinutes: 3));
    expect((await repo.load()).sessionMinutes, 15);
    await repo.save(const StudyPreferences(sessionMinutes: 500));
    expect((await repo.load()).sessionMinutes, 120);
  });

  test('clearing the preferred time goes back to 18:00', () async {
    await repo.save(
      const StudyPreferences(preferredTime: TimeOfDayValue(21, 30)),
    );
    final p = await repo.load();
    await repo.save(p.copyWith(clearPreferredTime: true));
    final cleared = await repo.load();
    expect(cleared.preferredTime, isNull);
    expect(cleared.reminderTime.value, '18:00');
  });

  test(
    'unknown or broken values from another device fall back to defaults',
    () async {
      await db
          .into(db.studyPreferences)
          .insert(
            StudyPreferencesCompanion.insert(
              id: 'x',
              restDays: const Value('["sat","holiday",5]'),
              preferredTime: const Value('25:00'),
              taskOrder: const Value('alphabetical'),
              mix: const Value('only_cards'),
            ),
          );
      final p = await repo.load();
      expect(p.restDays, {DateTime.saturday});
      expect(p.preferredTime, isNull);
      expect(p.taskOrder, TaskOrder.courseOrder);
      expect(p.mix, StudyMix.balanced);

      await db
          .update(db.studyPreferences)
          .write(const StudyPreferencesCompanion(restDays: Value('not json')));
      expect((await repo.load()).restDays, isEmpty);
    },
  );

  test(
    'two rows (made on two devices before syncing): the oldest is used',
    () async {
      await db
          .into(db.studyPreferences)
          .insert(
            StudyPreferencesCompanion.insert(
              id: 'newer',
              breakMinutes: const Value(20),
              createdAt: Value(DateTime.utc(2026, 12, 6)),
            ),
          );
      await db
          .into(db.studyPreferences)
          .insert(
            StudyPreferencesCompanion.insert(
              id: 'older',
              breakMinutes: const Value(0),
              createdAt: Value(DateTime.utc(2026, 12, 5)),
            ),
          );
      expect((await repo.load()).breakMinutes, 0);

      await repo.save(const StudyPreferences(breakMinutes: 25));
      final older = await (db.select(
        db.studyPreferences,
      )..where((r) => r.id.equals('older'))).getSingle();
      expect(older.breakMinutes, 25);

      // A soft-deleted row is ignored.
      await (db.update(db.studyPreferences)..where((r) => r.id.equals('older')))
          .write(StudyPreferencesCompanion(deletedAt: Value(now)));
      expect((await repo.load()).breakMinutes, 20);
    },
  );

  test(
    'a row pulled from the server wins over an older local one (#247)',
    () async {
      await db
          .into(db.studyPreferences)
          .insert(
            StudyPreferencesCompanion.insert(
              id: 'local',
              breakMinutes: const Value(0),
              createdAt: Value(DateTime.utc(2026, 12, 5)),
            ),
          );
      await db
          .into(db.studyPreferences)
          .insert(
            StudyPreferencesCompanion.insert(
              id: 'server',
              breakMinutes: const Value(20),
              createdAt: Value(DateTime.utc(2026, 12, 6)),
              serverUpdatedAt: Value(DateTime.utc(2026, 12, 6, 1)),
            ),
          );
      expect((await repo.load()).breakMinutes, 20);

      await repo.save(const StudyPreferences(breakMinutes: 25));
      final server = await (db.select(
        db.studyPreferences,
      )..where((r) => r.id.equals('server'))).getSingle();
      expect(
        server.breakMinutes,
        25,
        reason: 'saved to the row the server has',
      );
      expect(server.dirty, isTrue);
    },
  );

  test('watch emits defaults first, then every change', () async {
    final seen = <int>[];
    final sub = repo.watch().listen((p) => seen.add(p.sessionMinutes));
    addTearDown(sub.cancel);
    await pumpEventQueue();
    await repo.save(const StudyPreferences(sessionMinutes: 60));
    await pumpEventQueue();
    await repo.save(const StudyPreferences(sessionMinutes: 60, aiAdvice: true));
    await pumpEventQueue();
    expect(seen, [45, 60, 60]);
  });
}
