import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/db/study_preferences_repository.dart';
import 'package:study_app/core/planner/activity.dart';
import 'package:study_app/core/planner/planner.dart';

/// Break dates in the preferences and "Plan it anyway" pins (contracts §2.11 / §2.15, v10,
/// issue #179 / #264).
void main() {
  late AppDatabase db;
  late DateTime now;
  late StudyPreferencesRepository prefs;
  late StudyPlanRepository plans;
  final today = CalendarDate(2026, 12, 7);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 7, 9);
    prefs = StudyPreferencesRepository(db, clock: () => now, random: Random(1));
    plans = StudyPlanRepository(
      db,
      clock: () => now,
      random: Random(2),
      preferences: prefs,
    );
  });
  tearDown(() => db.close());

  group('break dates', () {
    test('saved sorted as YYYY-MM-DD and read back', () async {
      await prefs.save(
        StudyPreferences(
          breakDates: {CalendarDate(2026, 12, 25), CalendarDate(2026, 12, 24)},
        ),
      );
      final row = await db.select(db.studyPreferences).getSingle();
      expect(row.breakDates, '["2026-12-24","2026-12-25"]');
      expect(row.dirty, isTrue);
      final loaded = await prefs.load();
      expect(loaded.breakDates, {
        CalendarDate(2026, 12, 24),
        CalendarDate(2026, 12, 25),
      });
      expect(loaded.isBreakDate(CalendarDate(2026, 12, 24)), isTrue);
      expect(loaded.isBreakDate(today), isFalse);
    });

    test('dates more than 30 days back are removed when saving', () async {
      await prefs.save(
        StudyPreferences(
          breakDates: {
            today.addDays(-31),
            today.addDays(-30),
            today.addDays(3),
          },
        ),
      );
      expect((await prefs.load()).breakDates, {
        today.addDays(-30),
        today.addDays(3),
      });
    });

    test('at most 120: the latest are kept', () async {
      final many = {for (var i = 0; i < 130; i++) today.addDays(i)};
      await prefs.save(StudyPreferences(breakDates: many));
      final kept = (await prefs.load()).breakDates;
      expect(kept, hasLength(StudyPreferences.maxBreakDates));
      expect(kept, isNot(contains(today)));
      expect(kept, contains(today.addDays(129)));
    });

    test('saving the same dates again writes nothing', () async {
      final p = StudyPreferences(breakDates: {today.addDays(1)});
      await prefs.save(p);
      await (db.update(db.studyPreferences))
          .write(const StudyPreferencesCompanion(dirty: Value(false)));
      await prefs.save(p);
      expect((await db.select(db.studyPreferences).getSingle()).dirty, isFalse);
    });

    test('malformed or impossible dates from elsewhere are skipped', () {
      expect(
        StudyPreferencesRepository.parseBreakDates(
          '["2026-12-24", "2026-02-30", "24.12.2026", 5, "2026-12-24"]',
        ),
        {CalendarDate(2026, 12, 24)},
      );
      expect(StudyPreferencesRepository.parseBreakDates('nonsense'), isEmpty);
      expect(StudyPreferencesRepository.parseBreakDates('{}'), isEmpty);
    });
  });

  test('the plan leaves break dates empty and says why (#264)', () async {
    for (var i = 0; i < 4; i++) {
      await db
          .into(db.lectures)
          .insert(
            LecturesCompanion.insert(
              id: 'b$i',
              courseId: 'c9',
              sourceFileId: 'sb$i',
              title: 'B $i',
              orderIndex: Value(i),
              outputLanguage: 'en',
              estimatedMinutes: const Value(60),
            ),
          );
    }
    final christmas = today.addDays(2);
    await prefs.save(StudyPreferences(breakDates: {christmas}));
    final plan = await plans.savePlan(
      courseId: 'c9',
      examDate: today.addDays(10),
      hoursPerDay: const WeeklyHours.everyDay(2),
    );
    expect(plan.tasksOn(christmas), isEmpty);
    expect(
      plan.adjustments,
      contains(PlanAdjustment.breakDate('$christmas', 120)),
    );

    // Removing the break date plans that day again.
    await prefs.save(const StudyPreferences());
    await plans.regenerate('c9');
    final again = (await plans.watchPlan('c9', anyGoal: true).first)!;
    expect(again.adjustments.where((a) => a.code == 'break_date'), isEmpty);
  });

  group('pinned lectures', () {
    setUp(() async {
      for (var i = 0; i < 2; i++) {
        await db
            .into(db.lectures)
            .insert(
              LecturesCompanion.insert(
                id: 'l$i',
                courseId: 'c1',
                sourceFileId: 's$i',
                title: 'Lecture $i',
                orderIndex: Value(i),
                outputLanguage: 'en',
                estimatedMinutes: const Value(60),
              ),
            );
      }
      await db
          .into(db.lectures)
          .insert(
            LecturesCompanion.insert(
              id: 'other',
              courseId: 'c2',
              sourceFileId: 's9',
              title: 'Other course',
              outputLanguage: 'en',
            ),
          );
    });

    Future<StudyPlanView> plan() async =>
        (await plans.watchPlan('c1', anyGoal: true).first)!;

    Future<StudyPlanRow> row() => db.select(db.studyPlans).getSingle();

    test('pin and unpin are saved on the plan and synced', () async {
      await plans.savePlan(
        courseId: 'c1',
        examDate: today.addDays(14),
        hoursPerDay: const WeeklyHours.everyDay(2),
      );
      expect((await plan()).pinnedLectureIds, isEmpty);

      await plans.pinLecture('c1', 'l1');
      await plans.pinLecture('c1', 'l0');
      await plans.pinLecture('c1', 'l1'); // twice is fine
      expect((await plan()).pinnedLectureIds, {'l0', 'l1'});
      final r = await row();
      expect(jsonDecode(r.pinnedLectureIds), ['l0', 'l1']);
      expect(r.dirty, isTrue);

      await plans.unpinLecture('c1', 'l0');
      expect((await plan()).pinnedLectureIds, {'l1'});
    });

    test('pins survive regenerating and saving the plan again', () async {
      await plans.savePlan(
        courseId: 'c1',
        examDate: today.addDays(14),
        hoursPerDay: const WeeklyHours.everyDay(2),
      );
      await plans.pinLecture('c1', 'l0');
      await plans.regenerate('c1');
      await plans.savePlan(
        courseId: 'c1',
        examDate: today.addDays(20),
        hoursPerDay: const WeeklyHours.everyDay(1),
      );
      expect((await plan()).pinnedLectureIds, {'l0'});
    });

    test(
      'nothing happens without a plan or for another course\'s lecture',
      () async {
        await plans.pinLecture('c1', 'l0');
        expect(await db.select(db.studyPlans).get(), isEmpty);

        await plans.savePlan(
          courseId: 'c1',
          examDate: today.addDays(14),
          hoursPerDay: const WeeklyHours.everyDay(2),
        );
        await plans.pinLecture('c1', 'other');
        await plans.pinLecture('c1', 'missing');
        await plans.unpinLecture('c1', 'l0');
        expect((await plan()).pinnedLectureIds, isEmpty);
      },
    );

    test('malformed pins from elsewhere are skipped', () {
      expect(StudyPlanRepository.pinnedIdsOf('["a", 3, "", "b"]'), {'a', 'b'});
      expect(StudyPlanRepository.pinnedIdsOf('x'), isEmpty);
    });
  });
}
