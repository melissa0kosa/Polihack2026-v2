import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/planner/activity.dart';
import 'package:study_app/core/planner/planner.dart';

void main() {
  group('pace', () {
    test('needs 3 measured tasks', () {
      expect(paceFactor([(60, 90), (60, 90)]), isNull);
      expect(paceFactor([(60, 90), (60, 90), (60, 90)]), 1.5);
    });

    test('total actual over total estimated, clamped to 0.5–2.0', () {
      expect(paceFactor([(30, 30), (60, 90), (30, 60)]), 1.5);
      expect(paceFactor([(10, 100), (10, 100), (10, 100)]), 2.0);
      expect(paceFactor([(100, 10), (100, 10), (100, 10)]), 0.5);
    });

    test('only the latest 20 count; zero estimates are skipped', () {
      final tasks = [
        for (var i = 0; i < 20; i++) (60, 60),
        for (var i = 0; i < 10; i++) (60, 120),
      ];
      expect(paceFactor(tasks), 1.0);
      expect(paceFactor([(0, 50), (0, 50), (60, 60), (60, 60)]), isNull);
    });
  });

  group('skipped weekdays', () {
    final monday = CalendarDate(2026, 11, 9);
    List<CalendarDate> weekdays(int weekday, int weeks) => [
      for (var w = 0; w < weeks; w++)
        monday.addDays(weekday - DateTime.monday + 7 * w),
    ];

    test('a weekday with fewer than 30% of its planned days done', () {
      final planned = [
        ...weekdays(DateTime.monday, 4),
        ...weekdays(DateTime.tuesday, 4),
      ];
      final done = {
        ...weekdays(DateTime.tuesday, 4),
        weekdays(DateTime.monday, 4).first,
      };
      expect(skippedWeekdays(plannedDays: planned, doneDays: done), {
        DateTime.monday,
      });
    });

    test('needs 3 planned days to judge a weekday', () {
      final planned = [
        ...weekdays(DateTime.monday, 2),
        ...weekdays(DateTime.tuesday, 4),
      ];
      expect(
        skippedWeekdays(
          plannedDays: planned,
          doneDays: weekdays(DateTime.tuesday, 4).toSet(),
        ),
        isEmpty,
      );
    });

    test('nothing done on any day: no weekday is singled out', () {
      final planned = [
        ...weekdays(DateTime.monday, 4),
        ...weekdays(DateTime.tuesday, 4),
      ];
      expect(skippedWeekdays(plannedDays: planned, doneDays: {}), isEmpty);
    });
  });

  group('lecture strength', () {
    test('weak: best recent score below 0.6, or 2+ lapses on average', () {
      expect(
        lectureStrength(recentScores: [0.5, 0.4, 0.55]),
        LectureStrength.weak,
      );
      expect(
        lectureStrength(recentScores: [0.9], averageLapses: 2),
        LectureStrength.weak,
      );
    });

    test('strong: best recent score 0.85+ and no lapses', () {
      expect(
        lectureStrength(recentScores: [0.5, 0.9], averageLapses: 0),
        LectureStrength.strong,
      );
      expect(
        lectureStrength(recentScores: [0.9], averageLapses: 0.5),
        LectureStrength.normal,
      );
    });

    test('only the latest 3 scores count; no data is normal', () {
      expect(
        lectureStrength(recentScores: [0.5, 0.5, 0.5, 0.95]),
        LectureStrength.weak,
      );
      expect(lectureStrength(recentScores: []), LectureStrength.normal);
    });
  });

  test('effective hours: rest days off, skipped weekdays halved', () {
    final h = effectiveHours(
      const WeeklyHours(mon: 3, tue: 2.5, wed: 0.5, sat: 4),
      restDays: {DateTime.saturday},
      skippedWeekdays: {DateTime.monday, DateTime.tuesday, DateTime.wednesday},
    );
    expect([h.mon, h.tue, h.wed, h.sat], [1.5, 1.0, 0.0, 0.0]);
    expect(h.validate(), isNull);
  });

  test('reason codes in contract form', () {
    expect(PlanAdjustment.pace(1.234).toJson(), {
      'code': 'pace',
      'factor': 1.23,
    });
    expect(PlanAdjustment.restDay(DateTime.sunday).toJson(), {
      'code': 'rest_day',
      'weekday': 'sun',
    });
    expect(PlanAdjustment.behind(30).toJson(), {
      'code': 'behind',
      'minutes': 30,
    });
    expect(PlanAdjustment.behind(30, lectureId: 'l1').toJson(), {
      'code': 'behind',
      'minutes': 30,
      'lecture_id': 'l1',
    });
    final round = PlanAdjustment.fromJson(
      PlanAdjustment.weakLecture('l2').toJson(),
    );
    expect(round, PlanAdjustment.weakLecture('l2'));
  });

  group('planner', () {
    final start = CalendarDate(2026, 12, 7);
    PlannerLecture lecture(
      String id,
      int order, {
      int minutes = 60,
      LectureStrength strength = LectureStrength.normal,
    }) => PlannerLecture(
      id: id,
      orderIndex: order,
      estimatedMinutes: minutes,
      strength: strength,
    );

    test('pace scales the learning still to do', () {
      final plan = generatePlan(
        PlannerInput(
          startDate: start,
          goal: PlanGoal.keepUp,
          hoursPerDay: const WeeklyHours.everyDay(4),
          lectures: [
            const PlannerLecture(
              id: 'a',
              orderIndex: 0,
              estimatedMinutes: 60,
              minutesDone: 20,
            ),
          ],
          pace: 1.5,
        ),
      );
      final learn = plan.tasks.where(
        (t) => t.type == PlanTaskType.learnLecture,
      );
      expect(learn.fold<int>(0, (s, t) => s + t.estimatedMinutes), 60);
    });

    test('session blocks: no task longer than one block', () {
      final plan = generatePlan(
        PlannerInput(
          startDate: start,
          examDate: start.addDays(20),
          hoursPerDay: const WeeklyHours.everyDay(3),
          lectures: [lecture('a', 0, minutes: 100)],
          sessionMinutes: 45,
        ),
      );
      final learn = plan.tasks
          .where((t) => t.type == PlanTaskType.learnLecture)
          .toList();
      expect(learn.map((t) => t.estimatedMinutes), [45, 45, 10]);
      expect(learn.every((t) => t.date == start), isTrue);
    });

    test('review: weak lectures twice as often, strong ones once', () {
      final plan = generatePlan(
        PlannerInput(
          startDate: start,
          goal: PlanGoal.revise,
          targetDate: start.addDays(9),
          hoursPerDay: const WeeklyHours.everyDay(0.5),
          lectures: [
            lecture('weak', 0, strength: LectureStrength.weak),
            lecture('normal', 1),
            lecture('strong', 2, strength: LectureStrength.strong),
          ],
        ),
      );
      int quizzes(String id) => plan.tasks
          .where((t) => t.type == PlanTaskType.quiz && t.lectureId == id)
          .length;
      expect(quizzes('strong'), 1);
      expect(quizzes('weak'), greaterThan(quizzes('normal')));
      // Still at most once a day per lecture.
      for (final t in plan.tasks.where((t) => t.type == PlanTaskType.quiz)) {
        expect(
          plan.tasks
              .where(
                (o) =>
                    o.type == PlanTaskType.quiz &&
                    o.date == t.date &&
                    o.lectureId == t.lectureId,
              )
              .length,
          1,
        );
      }
    });
  });

  group('hours_mismatch', () {
    final today = CalendarDate(2026, 12, 7);
    const hours = WeeklyHours(mon: 2, wed: 2, fri: 2); // 360 min a week

    List<(CalendarDate, int)> everyOtherDay(int minutes, {int days = 28}) => [
      for (var i = 1; i <= days; i += 2) (today.addDays(-i), minutes),
    ];

    test('studying much less than set: planned and actual per week', () {
      // 14 tasks x 20 min over 28 days = 70 min a week.
      final a = hoursMismatch(
        hours: hours,
        measured: everyOtherDay(20),
        since: today.addDays(-60),
        today: today,
      );
      expect(
        a,
        PlanAdjustment.hoursMismatch(plannedMinutes: 360, actualMinutes: 70),
      );
      expect(a!.toJson(), {
        'code': 'hours_mismatch',
        'planned_minutes': 360,
        'actual_minutes': 70,
      });
    });

    test('studying much more than set', () {
      // 14 tasks x 60 min over 28 days = 210 min a week, against 120 set.
      final a = hoursMismatch(
        hours: const WeeklyHours(mon: 1, wed: 1),
        measured: everyOtherDay(60),
        since: today.addDays(-60),
        today: today,
      );
      expect(a!.fields, {'planned_minutes': 120, 'actual_minutes': 210});
    });

    test('within 30% of the hours set: nothing', () {
      expect(
        hoursMismatch(
          hours: hours,
          measured: everyOtherDay(90), // 315 a week, 12.5% off
          since: today.addDays(-60),
          today: today,
        ),
        isNull,
      );
    });

    test('too little to judge: few tasks, a young plan, no hours', () {
      expect(
        hoursMismatch(
          hours: hours,
          measured: [(today.addDays(-1), 5), (today.addDays(-2), 5)],
          since: today.addDays(-60),
          today: today,
        ),
        isNull,
      );
      expect(
        hoursMismatch(
          hours: hours,
          measured: everyOtherDay(5, days: 6),
          since: today.addDays(-6),
          today: today,
        ),
        isNull,
      );
      expect(
        hoursMismatch(
          hours: const WeeklyHours(),
          measured: everyOtherDay(5),
          since: today.addDays(-60),
          today: today,
        ),
        isNull,
      );
    });

    test('a young plan is judged over the days it has existed', () {
      // 10 days old, 5 tasks x 20 min = 100 min in 10 days = 70 a week.
      final a = hoursMismatch(
        hours: hours,
        measured: everyOtherDay(20, days: 10),
        since: today.addDays(-10),
        today: today,
      );
      expect(a!.fields['actual_minutes'], 70);
    });

    test('only the last 28 days before today count', () {
      final a = hoursMismatch(
        hours: hours,
        measured: [
          ...everyOtherDay(20),
          (today, 500), // today: not yet
          (today.addDays(-40), 500), // too long ago
        ],
        since: today.addDays(-60),
        today: today,
      );
      expect(a!.fields['actual_minutes'], 70);
    });
  });
}
