import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/planner/planner.dart';

/// Break dates from the preferences (contracts §2.15 `break_dates`, v10, issue #264).
void main() {
  final monday = CalendarDate(2026, 12, 7);

  List<PlannerLecture> lectures(int n, {int minutes = 60}) => [
    for (var i = 0; i < n; i++)
      PlannerLecture(id: 'l$i', orderIndex: i, estimatedMinutes: minutes),
  ];

  int minutesOn(GeneratedPlan plan, CalendarDate date) => plan.tasks
      .where((t) => t.date == date)
      .fold(0, (s, t) => s + t.estimatedMinutes);

  GeneratedPlan plan({
    Set<CalendarDate> breaks = const {},
    int lectureCount = 6,
    double hours = 2,
    int dueCards = 0,
    PlanGoal goal = PlanGoal.exam,
    int examInDays = 14,
  }) => generatePlan(
    PlannerInput(
      startDate: monday,
      goal: goal,
      examDate: goal == PlanGoal.exam ? monday.addDays(examInDays) : null,
      hoursPerDay: WeeklyHours.everyDay(hours),
      lectures: lectures(lectureCount),
      dueCardCount: dueCards,
      breakDates: breaks,
    ),
  );

  test('nothing is planned on a break date, for every goal', () {
    final breaks = {monday, monday.addDays(1), monday.addDays(3)};
    for (final goal in PlanGoal.values) {
      final p = plan(breaks: breaks, goal: goal, dueCards: 30);
      for (final d in breaks) {
        expect(minutesOn(p, d), 0, reason: '$goal $d');
      }
      expect(p.tasks, isNotEmpty, reason: '$goal');
    }
  });

  test('the minutes move to other days, at most +50% on a day', () {
    final p = plan(breaks: {monday.addDays(1)}, lectureCount: 30);
    expect(p.breakDateMinutes, {monday.addDays(1): 120});
    for (final t in p.tasks.map((t) => t.date).toSet()) {
      expect(minutesOn(p, t), lessThanOrEqualTo(180), reason: '$t');
    }
    // 120 minutes over the 13 other days: each day gets 9 more.
    expect(minutesOn(p, monday), 120 + 9);
  });

  test('many break dates: each day takes at most +50%, and it may not fit', () {
    final breaks = {for (var i = 0; i < 10; i++) monday.addDays(i)};
    // 10 lectures: 600 min learning + quizzes + mock > 4 days × 180 min.
    final p = plan(breaks: breaks, lectureCount: 10);
    expect(plan(lectureCount: 10).fits, isTrue);
    for (var i = 10; i < 14; i++) {
      expect(
        minutesOn(p, monday.addDays(i)),
        lessThanOrEqualTo(180),
        reason: '${monday.addDays(i)}',
      );
    }
    expect(p.fits, isFalse);
    expect(p.breakDateMinutes, hasLength(10));
  });

  test('without break dates nothing changes', () {
    final p = plan();
    final q = plan(breaks: {monday.addDays(40)}); // outside the window
    expect(q.breakDateMinutes, isEmpty);
    expect(
      [for (final t in q.tasks) (t.date, t.type, t.estimatedMinutes)],
      [for (final t in p.tasks) (t.date, t.type, t.estimatedMinutes)],
    );
  });

  test('a break date with no study hours moves nothing', () {
    final p = generatePlan(
      PlannerInput(
        startDate: monday,
        examDate: monday.addDays(14),
        hoursPerDay: const WeeklyHours(mon: 2, tue: 2, wed: 2, thu: 2, fri: 2),
        lectures: lectures(3),
        breakDates: {monday.addDays(5)}, // a Saturday without hours
      ),
    );
    expect(p.breakDateMinutes, isEmpty);
  });

  test('the mock exam moves off a break date on the last day', () {
    final p = plan(breaks: {monday.addDays(13)}, lectureCount: 3);
    final mocks = p.tasks.where((t) => t.type == PlanTaskType.mockExam);
    expect(mocks, isNotEmpty);
    expect(mocks.every((t) => t.date != monday.addDays(13)), isTrue);
    expect(p.fits, isTrue);
  });
}
