import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/db/study_preferences_repository.dart';
import 'package:study_app/core/planner/planner.dart';

/// Plans that overlap are generated together (contracts §2.11, v10, issue #179 / #264).
void main() {
  late AppDatabase db;
  late StudyPlanRepository repo;
  final monday = CalendarDate(2026, 12, 7);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    DateTime clock() => DateTime(2026, 12, 7, 9);
    repo = StudyPlanRepository(
      db,
      clock: clock,
      random: Random(1),
      preferences: StudyPreferencesRepository(db, clock: clock),
    );
    for (final (course, name) in [('ca', 'Algebra'), ('cb', 'Biology')]) {
      await db
          .into(db.courses)
          .insert(
            CoursesCompanion.insert(id: course, name: name, source: 'manual'),
          );
      for (var i = 0; i < 8; i++) {
        await db
            .into(db.lectures)
            .insert(
              LecturesCompanion.insert(
                id: '$course-l$i',
                courseId: course,
                sourceFileId: '$course-s$i',
                title: '$name $i',
                orderIndex: Value(i),
                outputLanguage: 'en',
                estimatedMinutes: const Value(90),
              ),
            );
      }
    }
  });
  tearDown(() => db.close());

  Future<StudyPlanView> plan(String course) async =>
      (await repo.watchPlan(course, anyGoal: true).first)!;

  int minutesOn(StudyPlanView p, CalendarDate d) =>
      p.tasksOn(d).fold(0, (s, t) => s + t.estimatedMinutes);

  Future<void> exams({int a = 10, int b = 12}) async {
    await repo.savePlan(
      courseId: 'ca',
      examDate: monday.addDays(a),
      hoursPerDay: const WeeklyHours.everyDay(2),
    );
    await repo.savePlan(
      courseId: 'cb',
      examDate: monday.addDays(b),
      hoursPerDay: const WeeklyHours.everyDay(2),
    );
  }

  test(
    'two close exams share each day instead of both taking it all',
    () async {
      await exams();
      final a = await plan('ca'), b = await plan('cb');
      for (var i = 0; i < 12; i++) {
        final d = monday.addDays(i);
        expect(
          minutesOn(a, d) + minutesOn(b, d),
          lessThanOrEqualTo(120 + 10), // a break may round up a block
          reason: '$d',
        );
      }
      // Both get time on the first day (interleave).
      expect(minutesOn(a, monday), greaterThan(0));
      expect(minutesOn(b, monday), greaterThan(0));
      expect(a.adjustments.where((x) => x.code == 'exam_clash'), isNotEmpty);
      expect(
        a.adjustments
            .firstWhere((x) => x.code == 'exam_clash')
            .fields['course_id'],
        'cb',
      );
    },
  );

  test('saving the second plan also updates the first one', () async {
    await repo.savePlan(
      courseId: 'ca',
      examDate: monday.addDays(10),
      hoursPerDay: const WeeklyHours.everyDay(2),
    );
    final alone = minutesOn(await plan('ca'), monday);
    await repo.savePlan(
      courseId: 'cb',
      examDate: monday.addDays(12),
      hoursPerDay: const WeeklyHours.everyDay(2),
    );
    expect(minutesOn(await plan('ca'), monday), lessThan(alone));
  });

  test('moving an exam far away gives the other plan its days back', () async {
    await repo.savePlan(
      courseId: 'ca',
      examDate: monday.addDays(10),
      hoursPerDay: const WeeklyHours.everyDay(2),
    );
    final alone = minutesOn(await plan('ca'), monday);
    await exams();
    expect(minutesOn(await plan('ca'), monday), lessThan(alone));
    await repo.savePlan(
      courseId: 'cb',
      goal: PlanGoal.exam,
      examDate: monday.addDays(200),
      hoursPerDay: const WeeklyHours(sat: 1),
    );
    final a = await plan('ca');
    // Biology now only has Saturdays: Algebra has its weekdays to itself again.
    expect(
      a.adjustments
          .where((x) => x.code == 'exam_clash')
          .map((x) => CalendarDate.parse('${x.fields['date']}').weekday)
          .toSet(),
      {DateTime.saturday},
    );
    expect(minutesOn(a, monday), alone);
  });

  test('regenerating gives the same split (every device agrees)', () async {
    await exams();
    String shape(StudyPlanView p) =>
        [for (final t in p.tasks) '${t.date} ${t.type} ${t.estimatedMinutes}']
            .join('\n');
    final before = (shape(await plan('ca')), shape(await plan('cb')));
    await repo.regenerateAll();
    expect((shape(await plan('ca')), shape(await plan('cb'))), before);
  });
}
