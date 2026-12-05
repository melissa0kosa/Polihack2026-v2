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

/// Regeneration uses the study preferences and the student's activity (contracts §2.15, #174).
void main() {
  late AppDatabase db;
  late DateTime now;
  late StudyPlanRepository repo;
  late StudyPreferencesRepository prefs;
  final monday = CalendarDate(2026, 12, 7);
  final exam = monday.addDays(14);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 7, 9); // local Monday morning
    prefs = StudyPreferencesRepository(db, clock: () => now);
    repo = StudyPlanRepository(
      db,
      clock: () => now,
      random: Random(1),
      preferences: prefs,
    );
    for (var i = 0; i < 3; i++) {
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
  });
  tearDown(() => db.close());

  Future<StudyPlanView> save({
    WeeklyHours hours = const WeeklyHours.everyDay(2),
  }) => repo.savePlan(courseId: 'c1', examDate: exam, hoursPerDay: hours);

  Future<StudyPlanView> current() async =>
      (await repo.watchPlan('c1', anyGoal: true).first)!;

  test('defaults: 45-minute blocks and no reason codes', () async {
    final plan = await save();
    expect(
      plan.tasks.every(
        (t) => t.estimatedMinutes <= 45 || t.type == 'mock_exam',
      ),
      isTrue,
    );
    expect(plan.adjustments, isEmpty);
    final row = await db.select(db.studyPlans).getSingle();
    expect(row.adjustments, '[]');
  });

  test('rest days: nothing planned on them, and the plan says why', () async {
    await prefs.save(
      const StudyPreferences(restDays: {DateTime.saturday, DateTime.sunday}),
    );
    final plan = await save();
    expect(
      plan.tasks.where(
        (t) =>
            t.date.weekday == DateTime.saturday ||
            t.date.weekday == DateTime.sunday,
      ),
      isEmpty,
    );
    expect(plan.adjustments, [
      PlanAdjustment.restDay(DateTime.saturday),
      PlanAdjustment.restDay(DateTime.sunday),
    ]);
    final stored = jsonDecode(
      (await db.select(db.studyPlans).getSingle()).adjustments,
    );
    expect(stored, [
      {'code': 'rest_day', 'weekday': 'sat'},
      {'code': 'rest_day', 'weekday': 'sun'},
    ]);
  });

  test('a rest day with no hours anyway is not mentioned', () async {
    await prefs.save(const StudyPreferences(restDays: {DateTime.sunday}));
    final plan = await save(hours: const WeeklyHours(mon: 2, tue: 2, wed: 2));
    expect(plan.adjustments, isEmpty);
  });

  test('longer study blocks from the preferences', () async {
    await prefs.save(
      const StudyPreferences(sessionMinutes: 60, breakMinutes: 0),
    );
    final plan = await save();
    final learn = plan.tasks.where((t) => t.type == 'learn_lecture');
    expect(learn.map((t) => t.estimatedMinutes).toSet(), {60});
  });

  test('breaks, order and mix come from the preferences', () async {
    await prefs.save(
      const StudyPreferences(
        sessionMinutes: 60,
        breakMinutes: 30,
        taskOrder: TaskOrder.hardestFirst,
        mix: StudyMix.moreCards,
      ),
    );
    final plan = await save();
    // 2 h a day: 60 min, a 30-minute break, then only 30 min fits.
    final firstDay = plan.tasks.where((t) => t.date == monday).toList();
    expect(firstDay.map((t) => t.estimatedMinutes), [60, 30]);
    // more_cards: a flashcard block on review days.
    expect(
      plan.tasks.where((t) => t.type == 'review_cards' && t.date != monday),
      isNotEmpty,
    );
  });

  test('missed tasks: behind codes, and the work is planned again', () async {
    await save();
    // Two days later, nothing ticked off.
    now = DateTime(2026, 12, 9, 9);
    await repo.regenerate('c1');
    final plan = await current();
    final behind = plan.adjustments.where((a) => a.code == 'behind').toList();
    expect(behind, isNotEmpty);
    expect(behind.first.fields['lecture_id'], 'l0');
    expect(
      behind.fold<int>(0, (s, a) => s + (a.fields['minutes']! as int)),
      greaterThan(0),
    );
    final learn = plan.tasks.where((t) => t.type == 'learn_lecture');
    expect(learn.map((t) => t.lectureId).toSet(), {'l0', 'l1', 'l2'});
    expect(
      learn.every((t) => t.date.compareTo(CalendarDate(2026, 12, 9)) >= 0),
      isTrue,
    );
  });

  Future<void> quiz(String lecture, double score, int minute) => db
      .into(db.quizAttempts)
      .insert(
        QuizAttemptsCompanion.insert(
          id: 'q-$lecture-$minute',
          courseId: 'c1',
          lectureId: Value(lecture),
          startedAt: DateTime.utc(2026, 12, 6, 10, minute),
          finishedAt: Value(DateTime.utc(2026, 12, 6, 10, minute + 1)),
          score: Value(score),
        ),
      );

  test('weak and strong lectures from quiz scores', () async {
    await quiz('l0', 0.4, 0);
    await quiz('l2', 0.9, 0);
    // Little time: not every lecture fits every day, so weak ones come up more often.
    final plan = await save(hours: const WeeklyHours.everyDay(0.5));
    expect(
      plan.adjustments,
      containsAll([
        PlanAdjustment.weakLecture('l0'),
        PlanAdjustment.strongLecture('l2'),
      ]),
    );
    int quizzes(String id) =>
        plan.tasks.where((t) => t.type == 'quiz' && t.lectureId == id).length;
    expect(quizzes('l2'), 1);
    expect(quizzes('l0'), greaterThan(quizzes('l1')));
  });

  test('weak from often-forgotten flashcards', () async {
    for (var i = 0; i < 2; i++) {
      await db
          .into(db.flashcards)
          .insert(
            FlashcardsCompanion.insert(
              id: 'f$i',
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
              cardId: 'f$i',
              state: 'review',
              due: DateTime.utc(2027),
              lapses: Value(i == 0 ? 3 : 2),
            ),
          );
    }
    final plan = await save();
    expect(plan.adjustments, contains(PlanAdjustment.weakLecture('l1')));
  });

  test('pace from measured learn tasks scales the learning', () async {
    // Three earlier learn tasks of another plan took twice the estimate.
    for (var i = 0; i < 3; i++) {
      await db
          .into(db.studyTasks)
          .insert(
            StudyTasksCompanion.insert(
              id: 'old$i',
              planId: 'other',
              date: '2026-12-0${i + 1}',
              phase: 'learn',
              type: 'learn_lecture',
              estimatedMinutes: 30,
              doneAt: Value(DateTime.utc(2026, 12, i + 1, 18)),
              actualMinutes: const Value(60),
            ),
          );
    }
    final plan = await save();
    expect(plan.adjustments, contains(PlanAdjustment.pace(2.0)));
    final learnMinutes = plan.tasks
        .where((t) => t.type == 'learn_lecture')
        .fold<int>(0, (s, t) => s + t.estimatedMinutes);
    expect(learnMinutes, 3 * 60 * 2);
  });

  test('hours_mismatch: far less measured time than the hours set', () async {
    await save();
    final planId = (await db.select(db.studyPlans).getSingle()).id;
    // 10 measured tasks of 20 min over the last 4 weeks: 50 min a week against 14 h.
    for (var i = 0; i < 10; i++) {
      final date = monday.addDays(-28 + i * 2);
      await db
          .into(db.studyTasks)
          .insert(
            StudyTasksCompanion.insert(
              id: 'past$i',
              planId: planId,
              date: date.toString(),
              phase: 'review',
              type: 'quiz',
              estimatedMinutes: 15,
              doneAt: Value(DateTime.utc(date.year, date.month, date.day, 18)),
              actualMinutes: const Value(20),
            ),
          );
    }
    final plan = await save();
    expect(
      plan.adjustments,
      contains(
        PlanAdjustment.hoursMismatch(plannedMinutes: 840, actualMinutes: 50),
      ),
    );

    await prefs.save(const StudyPreferences(adaptToActivity: false));
    final plain = await save();
    expect(
      plain.adjustments.map((a) => a.code),
      isNot(contains('hours_mismatch')),
    );
  });

  test(
    'adapt to activity off: no pace or weak lectures, rest days still apply',
    () async {
      await quiz('l0', 0.4, 0);
      await prefs.save(
        const StudyPreferences(
          adaptToActivity: false,
          restDays: {DateTime.sunday},
        ),
      );
      final plan = await save();
      expect(plan.adjustments, [PlanAdjustment.restDay(DateTime.sunday)]);
    },
  );

  test(
    'skipped weekday: half the hours on a weekday that is never done',
    () async {
      // The plan existed for 4 weeks; tasks were ticked off on every weekday except Mondays.
      final start = monday.addDays(-28);
      await db
          .into(db.studyPlans)
          .insert(
            StudyPlansCompanion.insert(
              id: 'p1',
              courseId: 'c1',
              examDate: Value(exam.toString()),
              hoursPerDay: jsonEncode(const WeeklyHours.everyDay(2).toJson()),
              startDate: start.toString(),
              fits: true,
              requiredHoursPerDay: 1,
              generatedAt: DateTime.utc(2026, 11, 9),
            ),
          );
      for (var i = 0; i < 28; i++) {
        final day = start.addDays(i);
        await db
            .into(db.studyTasks)
            .insert(
              StudyTasksCompanion.insert(
                id: 'h$i',
                planId: 'p1',
                date: day.toString(),
                phase: 'review',
                type: 'review_cards',
                estimatedMinutes: 5,
                cardCount: const Value(5),
                doneAt: Value(
                  day.weekday == DateTime.monday
                      ? null
                      : DateTime(day.year, day.month, day.day, 12).toUtc(),
                ),
              ),
            );
      }
      await repo.regenerate('c1');
      final plan = await current();
      expect(
        plan.adjustments,
        contains(PlanAdjustment.skippedWeekday(DateTime.monday)),
      );
      final mondayMinutes = plan
          .tasksOn(monday.addDays(7))
          .fold<int>(0, (s, t) => s + t.estimatedMinutes);
      expect(mondayMinutes, lessThanOrEqualTo(60));
    },
  );

  test('unknown or broken stored codes are ignored by the view', () async {
    await save();
    await db
        .update(db.studyPlans)
        .write(
          const StudyPlansCompanion(
            adjustments: Value(
              '[{"code":"exam_clash","minutes":30},{"x":1},7]',
            ),
          ),
        );
    final plan = await current();
    expect(plan.adjustments.single.code, 'exam_clash');
    await db
        .update(db.studyPlans)
        .write(const StudyPlansCompanion(adjustments: Value('not json')));
    expect((await current()).adjustments, isEmpty);
  });
}
