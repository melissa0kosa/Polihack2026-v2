import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/plan_advisor.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/db/study_preferences_repository.dart';
import 'package:study_app/core/planner/activity.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/core/worker_client/worker_client.dart';
import 'package:study_app/core/worker_client/worker_models.dart';

/// Optional AI advice for the study plan (contracts §2.11 / §3.3, issue #174).
void main() {
  late AppDatabase db;
  late DateTime now;
  late StudyPlanRepository repo;
  late StudyPreferencesRepository prefs;
  final monday = CalendarDate(2026, 12, 7);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 7, 9);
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
              outputLanguage: 'ro',
              estimatedMinutes: const Value(60),
            ),
          );
    }
  });
  tearDown(() => db.close());

  Future<StudyPlanView> save() => repo.savePlan(
    courseId: 'c1',
    examDate: monday.addDays(14),
    hoursPerDay: const WeeklyHours.everyDay(2),
  );

  Future<StudyPlanView> current() async =>
      (await repo.watchPlan('c1', anyGoal: true).first)!;

  group('planner: AI review weights', () {
    List<String> quizzes(List<PlannerLecture> lectures) => [
      for (final t in generatePlan(
        PlannerInput(
          startDate: monday,
          goal: PlanGoal.revise,
          targetDate: monday.addDays(5),
          hoursPerDay: const WeeklyHours.everyDay(0.5),
          lectures: lectures,
        ),
      ).tasks)
        if (t.type == PlanTaskType.quiz) t.lectureId!,
    ];

    test('a high weight reviews a lecture like a weak one', () {
      final plain = quizzes([
        for (var i = 0; i < 3; i++) PlannerLecture(id: 'l$i', orderIndex: i),
      ]);
      final weighted = quizzes([
        const PlannerLecture(id: 'l0', orderIndex: 0, reviewWeight: 2.0),
        for (var i = 1; i < 3; i++) PlannerLecture(id: 'l$i', orderIndex: i),
      ]);
      int count(List<String> ids, String id) =>
          ids.where((x) => x == id).length;
      expect(count(weighted, 'l0'), greaterThan(count(plain, 'l0')));
    });

    test('a low weight reviews a weak lecture only once', () {
      final weighted = quizzes([
        const PlannerLecture(
          id: 'l0',
          orderIndex: 0,
          strength: LectureStrength.weak,
          reviewWeight: 0.5,
        ),
        for (var i = 1; i < 3; i++) PlannerLecture(id: 'l$i', orderIndex: i),
      ]);
      expect(weighted.where((x) => x == 'l0'), hasLength(1));
    });
  });

  group('repository', () {
    test(
      'advice is stored, kept on regeneration, dropped when turned off',
      () async {
        await prefs.save(const StudyPreferences(aiAdvice: true));
        await save();
        await repo.applyAdvice(
          'c1',
          weights: {'l1': 3.0, 'unknown': 1.5, 'l2': 1.0},
          text: 'Lecture 1 needs another round.',
        );
        var plan = await current();
        expect(plan.adviceText, 'Lecture 1 needs another round.');
        expect(plan.adjustments.where((a) => a.code == 'ai_weight'), [
          PlanAdjustment.aiWeight('l1', 2.0),
        ]);
        final row = await db.select(db.studyPlans).getSingle();
        expect(row.adviceText, 'Lecture 1 needs another round.');
        expect(row.dirty, isTrue);

        await repo.regenerate('c1');
        plan = await current();
        expect(plan.adviceText, 'Lecture 1 needs another round.');
        expect(plan.adjustments, contains(PlanAdjustment.aiWeight('l1', 2.0)));

        await prefs.save(const StudyPreferences());
        await repo.regenerate('c1');
        plan = await current();
        expect(plan.adviceText, isNull);
        expect(plan.adjustments.where((a) => a.code == 'ai_weight'), isEmpty);
      },
    );

    test(
      'applyAdvice does nothing with ai_advice off or without a plan',
      () async {
        await repo.applyAdvice('c1', weights: {'l1': 2.0}, text: 'x');
        expect(await db.select(db.studyPlans).get(), isEmpty);
        await save();
        await repo.applyAdvice('c1', weights: {'l1': 2.0}, text: 'x');
        expect((await current()).adviceText, isNull);
      },
    );

    test('the summary follows the contract and has no file content', () async {
      await save();
      await db
          .into(db.quizAttempts)
          .insert(
            QuizAttemptsCompanion.insert(
              id: 'a1',
              courseId: 'c1',
              lectureId: const Value('l0'),
              startedAt: DateTime.utc(2026, 12, 6),
              finishedAt: Value(DateTime.utc(2026, 12, 6, 1)),
              score: const Value(0.4),
              answers: const Value('[]'),
            ),
          );
      await db
          .into(db.quizAttempts)
          .insert(
            QuizAttemptsCompanion.insert(
              id: 'a2',
              courseId: 'c1',
              lectureId: const Value('l0'),
              startedAt: DateTime.utc(2026, 12, 6, 2),
              finishedAt: Value(DateTime.utc(2026, 12, 6, 3)),
              score: const Value(0.7),
              answers: const Value('[]'),
            ),
          );
      final summary = (await repo.adviceSummary('c1'))!;
      expect(summary.keys.toSet(), {
        'course_id',
        'goal',
        'days_left',
        'output_language',
        'pace',
        'weekday_done_rate',
        'preferences',
        'lectures',
        'other_exams',
      });
      expect(summary['other_exams'], isEmpty);
      expect(summary['course_id'], 'c1');
      expect(summary['goal'], 'exam');
      expect(summary['days_left'], 14);
      expect(summary['output_language'], 'ro');
      expect(summary['pace'], isNull);
      expect((summary['weekday_done_rate']! as Map).keys, [
        'mon',
        'tue',
        'wed',
        'thu',
        'fri',
        'sat',
        'sun',
      ]);
      expect(summary['preferences'], {
        'session_minutes': 45,
        'task_order': 'course_order',
        'mix': 'balanced',
      });
      final lectures = summary['lectures']! as List;
      expect(lectures, hasLength(3));
      final first = lectures.first as Map;
      expect(first['lecture_id'], 'l0');
      expect(first['title'], 'Lecture 0');
      expect(first['learned'], isFalse);
      expect(first['quiz_score'], 0.7); // best of the last 3
      expect(first['avg_lapses'], isNull);
      // Every open task of the lecture: learning and its quizzes.
      final plan = await current();
      expect(
        first['planned_minutes'],
        plan.tasks
            .where((t) => t.lectureId == 'l0' && t.doneAt == null)
            .fold<int>(0, (s, t) => s + t.estimatedMinutes),
      );
      expect(await repo.adviceSummary('none'), isNull);
    });
  });

  group('several exams (v10, #264)', () {
    setUp(() async {
      await prefs.save((await prefs.load()).copyWith(aiAdvice: true));
      for (final (id, name) in [('c1', 'Algebra'), ('c2', 'Biology')]) {
        await db
            .into(db.courses)
            .insert(
              CoursesCompanion.insert(id: id, name: name, source: 'manual'),
            );
      }
      for (var i = 0; i < 3; i++) {
        await db
            .into(db.lectures)
            .insert(
              LecturesCompanion.insert(
                id: 'm$i',
                courseId: 'c2',
                sourceFileId: 't$i',
                title: 'Bio $i',
                orderIndex: Value(i),
                outputLanguage: 'ro',
                estimatedMinutes: const Value(240),
              ),
            );
      }
      await save();
      await repo.savePlan(
        courseId: 'c2',
        examDate: monday.addDays(10),
        hoursPerDay: const WeeklyHours.everyDay(2),
      );
    });

    test('the summary lists the other exams', () async {
      final others = (await repo.adviceSummary('c1'))!['other_exams']! as List;
      expect(others, hasLength(1));
      final other = others.single as Map<String, Object?>;
      expect(other['course_id'], 'c2');
      expect(other['course_title'], 'Biology');
      expect(other['exam_date'], '${monday.addDays(10)}');
      expect(other['remaining_minutes'], greaterThan(0));
      expect(other['avg_quiz_score'], isNull);
    });

    test(
      'course weights are stored, clamped, and unknown ids dropped',
      () async {
        await repo.applyAdvice(
          'c1',
          weights: const {},
          courseWeights: const {'c1': 3.0, 'c2': 0.8, 'nope': 1.5},
          text: 'Biology first.',
        );
        final codes = {
          for (final a in (await current()).adjustments)
            if (a.code == 'ai_course_weight')
              a.fields['course_id']: a.fields['factor'],
        };
        expect(codes, {'c1': 2.0, 'c2': 0.8});
      },
    );

    test('a course weight moves time to that course on shared days', () async {
      // Biology's share of Monday, as Algebra's exam_clash code records it.
      Future<int> biologyOnMonday() async => [
        for (final a in (await current()).adjustments)
          if (a.code == 'exam_clash' && a.fields['date'] == '$monday')
            a.fields['minutes']! as int,
      ].single;

      final before = await biologyOnMonday();
      await repo.applyAdvice(
        'c1',
        weights: const {},
        courseWeights: const {'c1': 2.0, 'c2': 0.5},
        text: 'Algebra first.',
      );
      expect(await biologyOnMonday(), lessThan(before));
      // Turned off: the weights are gone and the split is as before.
      await prefs.save((await prefs.load()).copyWith(aiAdvice: false));
      await repo.regenerate('c1');
      expect(await biologyOnMonday(), before);
    });
  });

  group('PlanAdvisor', () {
    late List<Map<String, Object?>> asked;
    late Object? answer;
    Directory? dir;

    PlanAdvisor advisor({Directory? directory}) => PlanAdvisor(
      plans: repo,
      preferences: prefs,
      db: db,
      ask: (summary) async {
        asked.add(summary);
        final a = answer;
        if (a is Exception) throw a;
        return a! as PlanAdvice;
      },
      directory: directory == null ? null : () async => directory,
      clock: () => now,
    );

    setUp(() async {
      asked = [];
      answer = const PlanAdvice(
        weights: {'l0': 1.5},
        text: 'Start with Lecture 0.',
      );
      dir = Directory.systemTemp.createTempSync('advice_test');
      await save();
    });
    tearDown(() => dir?.deleteSync(recursive: true));

    test('nothing is asked while ai_advice is off', () async {
      await advisor().adviseAll();
      expect(asked, isEmpty);
    });

    test('once per plan per day, also after a restart', () async {
      await prefs.save(const StudyPreferences(aiAdvice: true));
      final a = advisor(directory: dir);
      await a.adviseAll();
      await a.adviseAll();
      expect(asked, hasLength(1));
      expect((await current()).adviceText, 'Start with Lecture 0.');

      await advisor(directory: dir).adviseAll(); // restarted the same day
      expect(asked, hasLength(1));

      now = now.add(const Duration(days: 1));
      await a.adviseAll();
      expect(asked, hasLength(2));
    });

    test('quota: nothing before retry_at', () async {
      await prefs.save(const StudyPreferences(aiAdvice: true));
      answer = WorkerException(
        'quota_exceeded',
        'used up',
        retryAt: now.add(const Duration(hours: 3)),
      );
      final a = advisor();
      await a.adviseAll();
      now = now.add(const Duration(hours: 2));
      await a.adviseAll();
      expect(asked, hasLength(1));
      expect((await current()).adviceText, isNull); // the plan stays as it is

      answer = const PlanAdvice(weights: {}, text: 'Fine.');
      now = now.add(const Duration(hours: 2));
      await a.adviseAll();
      expect(asked, hasLength(2));
      expect((await current()).adviceText, 'Fine.');
    });

    test(
      'offline: asked again next time; other errors: not again today',
      () async {
        await prefs.save(const StudyPreferences(aiAdvice: true));
        answer = const WorkerException('network_error', 'offline');
        final a = advisor();
        await a.adviseAll();
        await a.adviseAll();
        expect(asked, hasLength(2));

        answer = const WorkerException('generation_failed', 'down');
        final b = advisor();
        await b.adviseAll();
        await b.adviseAll();
        expect(asked, hasLength(3));
      },
    );

    test('turning ai_advice on asks at once; off removes the advice', () async {
      final a = advisor()..start();
      await pumpEventQueue();
      await prefs.save(const StudyPreferences(aiAdvice: true));
      await pumpEventQueue();
      await a.dispose(); // waits for the round it started
      expect(asked, hasLength(1));
      expect((await current()).adviceText, 'Start with Lecture 0.');

      final b = advisor()..start();
      await pumpEventQueue();
      await prefs.save(const StudyPreferences());
      await pumpEventQueue();
      await b.dispose();
      expect((await current()).adviceText, isNull);
    });
  });
}
