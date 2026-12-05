import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/plan_refresher.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/db/study_preferences_repository.dart';
import 'package:study_app/core/planner/planner.dart';

/// Records what the refresher asks for instead of regenerating.
class RecordingRepository extends StudyPlanRepository {
  RecordingRepository(super.db);

  final calls = <String>[];

  @override
  Future<void> regenerate(String courseId) async => calls.add(courseId);

  @override
  Future<void> regenerateAll() async => calls.add('*');
}

void main() {
  late AppDatabase db;
  late DateTime now;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 7, 9);
  });
  tearDown(() => db.close());

  Future<void> lecture(
    String id, {
    String course = 'c1',
    int order = 0,
    int? minutes = 60,
  }) => db
      .into(db.lectures)
      .insert(
        LecturesCompanion.insert(
          id: id,
          courseId: course,
          sourceFileId: 's-$id',
          title: id,
          orderIndex: Value(order),
          outputLanguage: 'en',
          estimatedMinutes: Value(minutes),
        ),
      );

  Future<void> wait([int ms = 80]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  /// Waits until [done] holds (#187): a fixed wait was too short under full-suite load.
  Future<void> until(
    bool Function() done, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final end = DateTime.now().add(timeout);
    while (!done() && DateTime.now().isBefore(end)) {
      await wait(10);
    }
  }

  group('triggers', () {
    late RecordingRepository repo;
    late PlanRefresher refresher;

    setUp(() async {
      await lecture('a');
      await lecture('x', course: 'c2');
      repo = RecordingRepository(db);
      refresher = PlanRefresher(
        db,
        repo,
        debounce: const Duration(milliseconds: 50),
        dayCheckInterval: const Duration(milliseconds: 30),
        clock: () => now,
      )..start();
    });
    tearDown(() => refresher.dispose());

    test('every plan is regenerated once at start', () async {
      await until(() => repo.calls.isNotEmpty);
      await wait();
      expect(repo.calls, ['*']);
    });

    test(
      'a bulk import regenerates only that course, once, after the debounce',
      () async {
        await wait();
        repo.calls.clear();
        for (var i = 1; i <= 20; i++) {
          await lecture('new$i', order: i);
        }
        await wait(20);
        expect(repo.calls, isEmpty, reason: 'still collecting');
        await until(() => repo.calls.isNotEmpty);
        await wait();
        expect(repo.calls, ['c1']);
      },
    );

    test(
      'processing results, reordering and deletion count as changes',
      () async {
        await wait();
        repo.calls.clear();
        Future<void> change(LecturesCompanion c) async {
          final before = repo.calls.length;
          await (db.update(
            db.lectures,
          )..where((l) => l.id.equals('x'))).write(c);
          await until(() => repo.calls.length > before);
        }

        await change(const LecturesCompanion(estimatedMinutes: Value(45)));
        await change(const LecturesCompanion(orderIndex: Value(4)));
        await change(LecturesCompanion(deletedAt: Value(DateTime.utc(2026))));
        expect(repo.calls, ['c2', 'c2', 'c2']);
      },
    );

    test('changes the planner does not read are ignored', () async {
      await wait();
      repo.calls.clear();
      await (db.update(db.lectures)..where((l) => l.id.equals('a'))).write(
        const LecturesCompanion(
          status: Value('processing'),
          dirty: Value(true),
        ),
      );
      await wait(150);
      expect(repo.calls, isEmpty);
    });

    test('a new day regenerates every plan', () async {
      await wait();
      repo.calls.clear();
      now = DateTime(2026, 12, 7, 23, 59);
      await wait();
      expect(repo.calls, isEmpty);
      now = DateTime(2026, 12, 8, 0, 1);
      await until(() => repo.calls.isNotEmpty);
      expect(repo.calls, ['*']);
    });

    test('nothing runs after dispose', () async {
      await wait();
      repo.calls.clear();
      await refresher.dispose();
      await lecture('late');
      now = DateTime(2026, 12, 9);
      await wait(150);
      expect(repo.calls, isEmpty);
    });
  });

  test('changed preferences regenerate every plan (#264)', () async {
    final prefs = StreamController<StudyPreferences>();
    final repo = RecordingRepository(db);
    final refresher = PlanRefresher(
      db,
      repo,
      debounce: const Duration(milliseconds: 50),
      dayCheckInterval: const Duration(hours: 1),
      clock: () => now,
      preferences: prefs.stream,
    )..start();
    addTearDown(() async {
      await refresher.dispose();
      await prefs.close();
    });
    await until(() => repo.calls.isNotEmpty);
    prefs.add(const StudyPreferences());
    await wait(150);
    expect(repo.calls, ['*'], reason: 'the first value is the start state');

    prefs.add(StudyPreferences(breakDates: {CalendarDate(2026, 12, 24)}));
    await until(() => repo.calls.length > 1);
    expect(repo.calls, ['*', '*']);

    prefs.add(StudyPreferences(breakDates: {CalendarDate(2026, 12, 24)}));
    await wait(150);
    expect(repo.calls, hasLength(2), reason: 'the same preferences again');
  });

  test('a lecture that syncs in later gets a task in the plan', () async {
    await lecture('l0');
    final repo = StudyPlanRepository(db, clock: () => now, random: Random(1));
    await repo.savePlan(
      courseId: 'c1',
      examDate: CalendarDate(2026, 12, 20),
      hoursPerDay: const WeeklyHours.everyDay(2),
    );
    final refresher = PlanRefresher(
      db,
      repo,
      debounce: const Duration(milliseconds: 20),
      clock: () => now,
    )..start();
    addTearDown(refresher.dispose);
    await wait();
    await refresher.idle;

    await lecture('l1', order: 1);
    await wait();
    await refresher.idle;

    final plan = await repo.watchPlan('c1').first;
    expect(
      plan!.tasks
          .where((t) => t.type == 'learn_lecture')
          .map((t) => t.lectureId),
      containsAll(['l0', 'l1']),
    );
  });
}
