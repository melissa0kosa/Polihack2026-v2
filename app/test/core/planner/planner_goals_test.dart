import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/planner/planner.dart';

void main() {
  final monday = CalendarDate(2026, 12, 7);

  List<PlannerLecture> lectures(int n, {int minutes = 60, double? score}) => [
    for (var i = 0; i < n; i++)
      PlannerLecture(
        id: 'l$i',
        orderIndex: i,
        estimatedMinutes: minutes,
        quizScore: score,
      ),
  ];

  GeneratedPlan plan(
    PlanGoal goal, {
    CalendarDate? exam,
    CalendarDate? target,
    double hours = 2,
    List<PlannerLecture>? lectureList,
    int due = 0,
    int usedToday = 0,
  }) => generatePlan(
    PlannerInput(
      startDate: monday,
      goal: goal,
      examDate: exam,
      targetDate: target,
      hoursPerDay: WeeklyHours.everyDay(hours),
      lectures: lectureList ?? lectures(3),
      dueCardCount: due,
      minutesUsedToday: usedToday,
    ),
  );

  Iterable<PlannedTask> ofType(GeneratedPlan p, PlanTaskType t) =>
      p.tasks.where((x) => x.type == t);

  int minutesOn(GeneratedPlan p, CalendarDate d) => p.tasks
      .where((t) => t.date == d)
      .fold(0, (sum, t) => sum + t.estimatedMinutes);

  group('PlanGoal.parse', () {
    test('known values', () {
      for (final g in PlanGoal.values) {
        expect(PlanGoal.parse(g.value, hasExamDate: false), g);
      }
    });
    test('unknown or missing: exam with an exam date, else keep_up', () {
      expect(PlanGoal.parse('cram', hasExamDate: true), PlanGoal.exam);
      expect(PlanGoal.parse(null, hasExamDate: false), PlanGoal.keepUp);
      expect(PlanGoal.parse('cram', hasExamDate: false), PlanGoal.keepUp);
    });
  });

  test('exam goal is unchanged; without an exam date it plans as keep_up', () {
    final exam = plan(PlanGoal.exam, exam: monday.addDays(10));
    expect(ofType(exam, PlanTaskType.mockExam), isNotEmpty);
    final noDate = plan(PlanGoal.exam);
    final keepUp = plan(PlanGoal.keepUp);
    expect(noDate.tasks.map((t) => '$t'), keepUp.tasks.map((t) => '$t'));
  });

  group('catch_up', () {
    test('learns missed lectures in course order by the target, then fits', () {
      final p = plan(
        PlanGoal.catchUp,
        target: monday.addDays(4),
        due: 30,
        lectureList: [...lectures(3).reversed], // order comes from orderIndex
      );
      expect(p.fits, isTrue);
      expect(p.tasks.first.type, PlanTaskType.reviewCards);
      expect(p.tasks.first.date, monday);
      final learn = ofType(p, PlanTaskType.learnLecture).toList();
      expect(learn.map((t) => t.lectureId).toSet().toList(), [
        'l0',
        'l1',
        'l2',
      ]);
      expect(learn.every((t) => t.phase == PlanPhase.learn), isTrue);
      expect(ofType(p, PlanTaskType.quiz), isEmpty);
      expect(ofType(p, PlanTaskType.mockExam), isEmpty);
      expect(
        p.tasks.every((t) => t.date.compareTo(monday.addDays(4)) <= 0),
        isTrue,
      );
    });

    test('the target day itself is planned (inclusive)', () {
      final p = plan(
        PlanGoal.catchUp,
        target: monday,
        hours: 1,
        lectureList: lectures(1),
      );
      expect(p.fits, isTrue);
      expect(p.tasks.single.date, monday);
    });

    test('too much for the target: does not fit, says the hours needed', () {
      final p = plan(
        PlanGoal.catchUp,
        target: monday.addDays(1),
        hours: 1,
        lectureList: lectures(6),
      );
      expect(p.fits, isFalse);
      expect(p.requiredHoursPerDay, 3); // 6 h over 2 days
      expect(minutesOn(p, monday), 60);
    });

    test(
      'without a target: as the hours allow, until everything is learned',
      () {
        final p = plan(PlanGoal.catchUp, hours: 1, lectureList: lectures(5));
        expect(p.fits, isTrue);
        expect(
          ofType(p, PlanTaskType.learnLecture).last.date,
          monday.addDays(4),
        );
        expect(p.requiredHoursPerDay, 1);
      },
    );

    test('a past target plans nothing and does not fit', () {
      final p = plan(PlanGoal.catchUp, target: monday.addDays(-1));
      expect(p.fits, isFalse);
      expect(p.tasks, isEmpty);
    });

    test('already caught up: only due cards', () {
      final p = plan(
        PlanGoal.catchUp,
        target: monday.addDays(3),
        due: 9,
        lectureList: [
          const PlannerLecture(
            id: 'l0',
            orderIndex: 0,
            estimatedMinutes: 60,
            minutesDone: 60,
          ),
        ],
      );
      expect(p.fits, isTrue);
      expect(p.tasks.single.type, PlanTaskType.reviewCards);
    });
  });

  group('keep_up', () {
    test('new lectures within the week, plus due cards; open-ended', () {
      final p = plan(
        PlanGoal.keepUp,
        hours: 1,
        due: 6,
        lectureList: lectures(2),
      );
      expect(p.fits, isTrue);
      expect(p.tasks.first.type, PlanTaskType.reviewCards);
      expect(
        ofType(p, PlanTaskType.learnLecture).map((t) => t.lectureId).toSet(),
        {'l0', 'l1'},
      );
      expect(
        p.tasks.every(
          (t) => t.date.compareTo(monday.addDays(keepUpDays - 1)) <= 0,
        ),
        isTrue,
      );
      expect(ofType(p, PlanTaskType.quiz), isEmpty);
    });

    test("a week's material that does not fit: required hours per day", () {
      final p = plan(PlanGoal.keepUp, hours: 0.5, lectureList: lectures(14));
      expect(p.fits, isFalse);
      expect(p.requiredHoursPerDay, 2); // 14 h over 7 days
    });

    test('time already studied today is respected', () {
      final p = plan(
        PlanGoal.keepUp,
        hours: 1,
        usedToday: 60,
        lectureList: lectures(1),
      );
      expect(minutesOn(p, monday), 0);
      expect(p.tasks.single.date, monday.addDays(1));
    });
  });

  group('revise', () {
    test('quizzes weakest first, no learning, mock exam on the target day', () {
      final p = plan(
        PlanGoal.revise,
        target: monday.addDays(2),
        hours: 2,
        due: 3,
        lectureList: [
          const PlannerLecture(
            id: 'strong',
            orderIndex: 0,
            estimatedMinutes: 60,
            quizScore: 0.9,
          ),
          const PlannerLecture(
            id: 'weak',
            orderIndex: 1,
            estimatedMinutes: 60,
            quizScore: 0.2,
          ),
          const PlannerLecture(
            id: 'untested',
            orderIndex: 2,
            estimatedMinutes: 60,
          ),
        ],
      );
      expect(p.fits, isTrue);
      expect(ofType(p, PlanTaskType.learnLecture), isEmpty);
      expect(p.tasks.first.type, PlanTaskType.reviewCards);
      final quizzes = ofType(p, PlanTaskType.quiz).toList();
      expect(quizzes.take(3).map((t) => t.lectureId), [
        'untested',
        'weak',
        'strong',
      ]);
      expect(quizzes.every((t) => t.phase == PlanPhase.review), isTrue);
      final mock = ofType(p, PlanTaskType.mockExam).single;
      expect(mock.date, monday.addDays(2));
      expect(mock.phase, PlanPhase.finalPhase);
      // Each lecture at most once a day.
      for (var d = 0; d < 3; d++) {
        final ids = quizzes
            .where((t) => t.date == monday.addDays(d))
            .map((t) => t.lectureId);
        expect(ids.toSet().length, ids.length);
      }
      // Never more than the day's time.
      for (var d = 0; d < 3; d++) {
        expect(minutesOn(p, monday.addDays(d)), lessThanOrEqualTo(120));
      }
    });

    test('without a target: two weeks of quizzes and no mock exam', () {
      final p = plan(PlanGoal.revise, hours: 0.5, lectureList: lectures(2));
      expect(p.fits, isTrue);
      expect(ofType(p, PlanTaskType.mockExam), isEmpty);
      expect(
        ofType(p, PlanTaskType.quiz).last.date,
        monday.addDays(openReviseDays - 1),
      );
    });

    test('not enough time to quiz every lecture: does not fit', () {
      final p = plan(
        PlanGoal.revise,
        target: monday,
        hours: 0.5,
        lectureList: lectures(5),
      );
      expect(p.fits, isFalse);
      expect(p.requiredHoursPerDay, greaterThan(0.5));
    });

    test('no lectures: nothing to quiz, fits', () {
      final p = plan(
        PlanGoal.revise,
        target: monday.addDays(3),
        lectureList: const [],
      );
      expect(p.fits, isTrue);
      expect(p.tasks, isEmpty);
    });
  });

  test('every goal is deterministic', () {
    for (final g in PlanGoal.values) {
      final a = plan(
        g,
        exam: monday.addDays(9),
        target: monday.addDays(9),
        due: 12,
      );
      final b = plan(
        g,
        exam: monday.addDays(9),
        target: monday.addDays(9),
        due: 12,
      );
      expect(
        a.tasks.map((t) => '$t'),
        b.tasks.map((t) => '$t'),
        reason: g.value,
      );
    }
  });
}
