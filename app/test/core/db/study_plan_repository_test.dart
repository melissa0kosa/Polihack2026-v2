import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/planner/planner.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late StudyPlanRepository repo;
  final monday = CalendarDate(2026, 12, 7);
  final exam = monday.addDays(10);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 7, 9); // local Monday morning
    repo = StudyPlanRepository(db, clock: () => now, random: Random(1));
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

  Future<StudyPlanView> save({double hours = 2}) => repo.savePlan(
    courseId: 'c1',
    examDate: exam,
    hoursPerDay: WeeklyHours.everyDay(hours),
  );

  Future<List<StudyTaskRow>> liveTasks() =>
      (db.select(db.studyTasks)..where((t) => t.deletedAt.isNull())).get();

  test('savePlan stores the plan and its tasks, marked for sync', () async {
    final plan = await save();
    expect(plan.fits, isTrue);
    expect(plan.examDate, exam);
    expect(plan.startDate, monday);
    expect(plan.hoursPerDay.mon, 2);
    // Each 60-minute lecture is learned in study blocks of at most 45 min (the default).
    final learn = plan.tasks.where((t) => t.type == 'learn_lecture');
    for (final id in ['l0', 'l1', 'l2']) {
      expect(
        learn
            .where((t) => t.lectureId == id)
            .fold<int>(0, (s, t) => s + t.estimatedMinutes),
        60,
        reason: id,
      );
    }
    expect(learn.every((t) => t.estimatedMinutes <= 45), isTrue);
    expect(plan.tasks.where((t) => t.type == 'mock_exam'), hasLength(1));
    expect(plan.tasksOn(monday), isNotEmpty);

    final row = await db.select(db.studyPlans).getSingle();
    expect(row.dirty, isTrue);
    expect(row.hoursPerDay, contains('"sat":2.0'));
    expect((await liveTasks()).every((t) => t.dirty), isTrue);
    expect(RegExp(r'^[0-9a-f-]{36}$').hasMatch(row.id), isTrue);
  });

  test('a plan that does not fit says how many hours are needed', () async {
    // 3 h of lectures + quizzes + mock exam in 4 days at 0.5 h/day (2 h in total).
    final plan = await repo.savePlan(
      courseId: 'c1',
      examDate: monday.addDays(4),
      hoursPerDay: const WeeklyHours.everyDay(0.5),
    );
    expect(plan.fits, isFalse);
    expect(plan.requiredHoursPerDay, 1.5); // 285 min / 4 days = 71 min -> 1.5 h
  });

  test('invalid input is rejected', () async {
    expect(
      () => repo.savePlan(
        courseId: 'c1',
        examDate: monday,
        hoursPerDay: const WeeklyHours.everyDay(2),
      ),
      throwsArgumentError,
    );
    expect(
      () => repo.savePlan(
        courseId: 'c1',
        examDate: exam,
        hoursPerDay: const WeeklyHours(),
      ),
      throwsArgumentError,
    );
    expect(await db.select(db.studyPlans).get(), isEmpty);
  });

  test(
    'saving again keeps the same plan id and reuses unfinished tasks (#138)',
    () async {
      final first = await save();
      final second = await save(hours: 3);
      expect(second.id, first.id);
      expect(await db.select(db.studyPlans).get(), hasLength(1));
      expect(second.hoursPerDay.mon, 3);
      // The same lectures are still planned, so their rows (and ids) are kept.
      final firstIds = {for (final t in first.tasks) t.id};
      expect(
        second.tasks
            .where((t) => t.type == 'learn_lecture')
            .every((t) => firstIds.contains(t.id)),
        isTrue,
      );
      // Rows no longer planned are soft-deleted (synced), never removed.
      final rows = await db.select(db.studyTasks).get();
      final deleted = rows.where((t) => t.deletedAt != null).toList();
      expect(rows.length, second.tasks.length + deleted.length);
      expect(deleted.every((t) => t.dirty), isTrue);
    },
  );

  group('ticking tasks (#138)', () {
    test('ticking one task keeps the ids of the others', () async {
      final plan = await save();
      await repo.setTaskDone(plan.tasks.first.id, done: true);
      final after = (await repo.watchPlan('c1').first)!;
      final before = {for (final t in plan.tasks) t.id};
      expect(after.tasks.map((t) => t.id).toSet(), before);
    });

    test('two quick ticks from the same screen both count', () async {
      final plan = await save();
      final a = plan.tasks[0], b = plan.tasks[1];
      await repo.setTaskDone(a.id, done: true);
      await repo.setTaskDone(b.id, done: true); // id from the old screen
      final after = (await repo.watchPlan('c1').first)!;
      expect(
        after.tasks.where((t) => t.isDone).map((t) => t.id),
        unorderedEquals([a.id, b.id]),
      );
    });

    test('unticking keeps the task where it was', () async {
      final plan = await save();
      final task = plan.tasks.first;
      await repo.setTaskDone(task.id, done: true);
      await repo.setTaskDone(task.id, done: false);
      final after = (await repo.watchPlan('c1').first)!;
      final again = after.tasks.singleWhere((t) => t.id == task.id);
      expect(again.isDone, isFalse);
      expect(again.date, task.date);
    });

    test('a tick only writes what changed', () async {
      final plan = await save();
      await (db.update(db.studyTasks))
          .write(const StudyTasksCompanion(dirty: Value(false)));
      await repo.setTaskDone(plan.tasks.first.id, done: true);
      final dirty = await (db.select(
        db.studyTasks,
      )..where((t) => t.dirty.equals(true))).get();
      expect(dirty.map((t) => t.id), [plan.tasks.first.id]);
    });

    test('ticking a deleted task does nothing', () async {
      final plan = await save();
      final task = plan.tasks.first;
      await (db.update(db.studyTasks)..where((t) => t.id.equals(task.id)))
          .write(StudyTasksCompanion(deletedAt: Value(DateTime.utc(2026))));
      await repo.setTaskDone(task.id, done: true);
      final row = await (db.select(
        db.studyTasks,
      )..where((t) => t.id.equals(task.id))).getSingle();
      expect(row.doneAt, isNull);
    });
  });

  test('ticking a task off keeps it and plans the rest around it', () async {
    final plan = await save();
    // l0 is learned in two blocks (45 + 15 min); tick both off.
    final l0 = plan.tasks
        .where((t) => t.type == 'learn_lecture' && t.lectureId == 'l0')
        .toList();
    expect(l0.map((t) => t.estimatedMinutes), [45, 15]);
    await repo.setTaskDone(l0.first.id, done: true);
    final second = (await repo.watchPlan('c1').first)!.tasks.firstWhere(
      (t) => !t.isDone && t.type == 'learn_lecture' && t.lectureId == 'l0',
    );
    await repo.setTaskDone(second.id, done: true);

    final after = (await repo.watchPlan('c1').first)!;
    final done = after.tasks.where((t) => t.isDone).toList();
    expect(done.map((t) => t.id), unorderedEquals([l0.first.id, second.id]));
    // l0 is learned: no new learn task for it.
    expect(
      after.tasks
          .where((t) => !t.isDone && t.type == 'learn_lecture')
          .map((t) => t.lectureId),
      isNot(contains('l0')),
    );
    // 2 h today minus the 60 min done: at most 60 more minutes planned today.
    final plannedToday = after
        .tasksOn(monday)
        .where((t) => !t.isDone)
        .fold<int>(0, (s, t) => s + t.estimatedMinutes);
    expect(plannedToday, lessThanOrEqualTo(60));
  });

  test('un-ticking a task puts the work back into the plan', () async {
    final plan = await save();
    final task = plan.tasks.firstWhere((t) => t.type == 'learn_lecture');
    await repo.setTaskDone(task.id, done: true);
    await repo.setTaskDone(task.id, done: false);
    final after = (await repo.watchPlan('c1').first)!;
    expect(after.tasks.where((t) => t.isDone), isEmpty);
    expect(
      after.tasks
          .where((t) => t.type == 'learn_lecture')
          .map((t) => t.lectureId)
          .toSet(),
      {'l0', 'l1', 'l2'},
    );
  });

  test(
    'a missed day reflows: regenerating the next day starts from there',
    () async {
      await save(hours: 1);
      now = DateTime(2026, 12, 8, 9); // Tuesday, nothing was done on Monday
      await repo.regenerate('c1');
      final plan = (await repo.watchPlan('c1').first)!;
      expect(plan.startDate, monday.addDays(1));
      expect(plan.tasks.every((t) => t.date.compareTo(monday) > 0), isTrue);
      expect(
        plan.tasks
            .where((t) => t.type == 'learn_lecture')
            .fold<int>(0, (s, t) => s + t.estimatedMinutes),
        180,
      );
    },
  );

  test('due cards of this course become today\'s review task', () async {
    Future<void> card(
      String id,
      String course,
      DateTime due, {
      DateTime? deleted,
    }) async {
      await db
          .into(db.flashcards)
          .insert(
            FlashcardsCompanion.insert(
              id: id,
              lectureId: 'l0',
              courseId: course,
              front: 'Q',
              back: 'A',
              bloomLevel: 'remember',
              deletedAt: Value(deleted),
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

    await card('due1', 'c1', DateTime(2026, 12, 6));
    await card('due2', 'c1', DateTime(2026, 12, 7, 20));
    await card('later', 'c1', DateTime(2026, 12, 9));
    await card('other', 'c2', DateTime(2026, 12, 6));
    await card(
      'gone',
      'c1',
      DateTime(2026, 12, 6),
      deleted: DateTime(2026, 12, 6),
    );

    final plan = await save();
    final review = plan.tasks.singleWhere((t) => t.type == 'review_cards');
    expect(review.cardCount, 2);
    expect(review.date, monday);
  });

  test('lectures with low quiz scores are reviewed first', () async {
    Future<void> attempt(String lecture, double score) => db
        .into(db.quizAttempts)
        .insert(
          QuizAttemptsCompanion.insert(
            id: 'a-$lecture-$score',
            courseId: 'c1',
            lectureId: Value(lecture),
            startedAt: DateTime.utc(2026, 12, 6),
            finishedAt: Value(DateTime.utc(2026, 12, 6, 1)),
            score: Value(score),
          ),
        );
    await attempt('l0', 0.9);
    await attempt('l1', 0.2);
    await attempt('l2', 0.95);

    final plan = await save(hours: 3);
    final quizzes = plan.tasks.where((t) => t.type == 'quiz').toList();
    expect(quizzes.first.lectureId, 'l1');
  });

  test('regenerate does nothing without a plan, or after the exam', () async {
    await repo.regenerate('c1');
    expect(await db.select(db.studyPlans).get(), isEmpty);

    final plan = await save();
    now = DateTime(2026, 12, 20);
    await repo.regenerateAll();
    final after = (await repo.watchPlan('c1').first)!;
    expect(after.tasks.map((t) => t.id), plan.tasks.map((t) => t.id));
  });

  test('watchPlan emits again when a task changes', () async {
    final plan = await save();
    final stream = repo.watchPlan('c1');
    final events = <int>[];
    final sub = stream.listen(
      (p) => events.add(p!.tasks.where((t) => t.isDone).length),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await repo.setTaskDone(plan.tasks.first.id, done: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await sub.cancel();
    expect(events.first, 0);
    expect(events.last, 1);
  });

  group('plan goals (contracts v4, #93)', () {
    test(
      'saving an exam plan sets the goal and clears a target date',
      () async {
        final plan = await save();
        await (db.update(
          db.studyPlans,
        )..where((p) => p.id.equals(plan.id))).write(
          const StudyPlansCompanion(
            goal: Value('revise'),
            examDate: Value(null),
            targetDate: Value('2027-01-10'),
          ),
        );
        await save();
        final row = await db.select(db.studyPlans).getSingle();
        expect(row.id, plan.id, reason: 'same plan, updated');
        expect(row.goal, 'exam');
        expect(row.examDate, exam.toString());
        expect(row.targetDate, isNull);
      },
    );

    test('a catch-up plan: no exam date, a target, learning tasks', () async {
      final plan = await repo.savePlan(
        courseId: 'c1',
        goal: PlanGoal.catchUp,
        examDate: exam, // ignored: not an exam plan
        targetDate: monday.addDays(5),
        hoursPerDay: WeeklyHours.everyDay(2),
      );
      expect(plan.goal, PlanGoal.catchUp);
      expect(plan.examDateOrNull, isNull);
      expect(() => plan.examDate, throwsStateError);
      expect(plan.targetDate, monday.addDays(5));
      expect(plan.fits, isTrue);
      expect(plan.tasks.map((t) => t.type).toSet(), {'learn_lecture'});
      final row = await db.select(db.studyPlans).getSingle();
      expect(row.goal, 'catch_up');
      expect(row.examDate, isNull);
      expect(row.targetDate, monday.addDays(5).toString());
      expect(row.dirty, isTrue);
    });

    test(
      'watchPlan shows other goals only when asked (screens keep working)',
      () async {
        await repo.savePlan(
          courseId: 'c1',
          goal: PlanGoal.keepUp,
          hoursPerDay: WeeklyHours.everyDay(1),
        );
        expect(await repo.watchPlan('c1').first, isNull);
        final any = await repo.watchPlan('c1', anyGoal: true).first;
        expect(any!.goal, PlanGoal.keepUp);
        expect(any.tasks, isNotEmpty);
      },
    );

    test('changing the goal updates the same plan and clears dates that no longer apply', () async {
      final first = await repo.savePlan(
        courseId: 'c1',
        goal: PlanGoal.revise,
        targetDate: monday.addDays(3),
        hoursPerDay: WeeklyHours.everyDay(2),
      );
      final second = await repo.savePlan(
        courseId: 'c1',
        goal: PlanGoal.keepUp,
        targetDate: monday.addDays(3), // ignored for keep_up
        hoursPerDay: WeeklyHours.everyDay(2),
      );
      expect(second.id, first.id);
      expect(second.targetDate, isNull);
      final third = await save(); // back to an exam plan
      expect(third.id, first.id);
      expect(third.goal, PlanGoal.exam);
      expect(third.examDate, exam);
      expect(await db.select(db.studyPlans).get(), hasLength(1));
    });

    test('date checks per goal', () async {
      expect(
        () =>
            repo.savePlan(courseId: 'c1', hoursPerDay: WeeklyHours.everyDay(1)),
        throwsArgumentError,
        reason: 'an exam plan needs an exam date',
      );
      expect(
        () => repo.savePlan(
          courseId: 'c1',
          goal: PlanGoal.catchUp,
          targetDate: monday.addDays(-1),
          hoursPerDay: WeeklyHours.everyDay(1),
        ),
        throwsArgumentError,
      );
      final today = await repo.savePlan(
        courseId: 'c1',
        goal: PlanGoal.revise,
        targetDate: monday, // today is fine (inclusive)
        hoursPerDay: WeeklyHours.everyDay(1),
      );
      expect(today.targetDate, monday);
    });

    test(
      'regenerate: every goal reflows; a passed target is left alone',
      () async {
        await repo.savePlan(
          courseId: 'c1',
          goal: PlanGoal.catchUp,
          targetDate: monday.addDays(2),
          hoursPerDay: WeeklyHours.everyDay(1),
        );
        final before = await liveTasks();
        now = now.add(const Duration(days: 1)); // a day passes, nothing done
        await repo.regenerate('c1');
        final after = await liveTasks();
        expect(
          after.every(
            (t) => t.date.compareTo(monday.addDays(1).toString()) >= 0,
          ),
          isTrue,
        );
        expect(after, isNot(equals(before)));

        now = now.add(const Duration(days: 5)); // the target has passed
        final kept = await liveTasks();
        await repo.regenerate('c1');
        expect((await liveTasks()).map((t) => t.id), kept.map((t) => t.id));
      },
    );

    test('a synced plan with an unknown goal and no exam date is planned as keep_up', () async {
      await db
          .into(db.studyPlans)
          .insert(
            StudyPlansCompanion.insert(
              id: 'p-future',
              courseId: 'c1',
              goal: const Value('cram'),
              hoursPerDay:
                  '{"mon":1,"tue":1,"wed":1,"thu":1,"fri":1,"sat":0,"sun":0}',
              startDate: monday.toString(),
              fits: true,
              requiredHoursPerDay: 1,
              generatedAt: DateTime.utc(2026, 12, 7),
            ),
          );
      final view = await repo.watchPlan('c1', anyGoal: true).first;
      expect(view!.goal, PlanGoal.keepUp);
      await repo.regenerateAll();
      expect(await liveTasks(), isNotEmpty);
    });
  });
}
