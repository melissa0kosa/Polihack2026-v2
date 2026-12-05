import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/planner/planner.dart';

/// Breaks, task order and study mix from the preferences (contracts §2.15, issue #174).
void main() {
  final monday = CalendarDate(2026, 12, 7);

  PlannerLecture lecture(
    String id,
    int order, {
    int minutes = 60,
    double? score,
    LectureStrength strength = LectureStrength.normal,
  }) => PlannerLecture(
    id: id,
    orderIndex: order,
    estimatedMinutes: minutes,
    quizScore: score,
    strength: strength,
  );

  List<int> minutesOn(GeneratedPlan plan, CalendarDate date) => [
    for (final t in plan.tasks)
      if (t.date == date) t.estimatedMinutes,
  ];

  /// Every day's blocks plus the breaks between them fit the day's hours.
  void expectBreaksFit(GeneratedPlan plan, double hours, int breakMinutes) {
    final byDate = <CalendarDate, List<int>>{};
    for (final t in plan.tasks) {
      (byDate[t.date] ??= []).add(t.estimatedMinutes);
    }
    for (final MapEntry(key: date, value: blocks) in byDate.entries) {
      final used =
          blocks.fold(0, (a, b) => a + b) + breakMinutes * (blocks.length - 1);
      expect(used, lessThanOrEqualTo(hours * 60), reason: '$date $blocks');
    }
  }

  group('breaks between blocks', () {
    test('a break before every block but the first, from the day\'s hours', () {
      final plan = generatePlan(
        PlannerInput(
          startDate: monday,
          goal: PlanGoal.keepUp,
          hoursPerDay: const WeeklyHours.everyDay(2),
          lectures: [lecture('l1', 0, minutes: 300)],
          sessionMinutes: 45,
          breakMinutes: 10,
        ),
      );
      // 45 + 10 + 45 = 100; after another break only 10 min would be left: too short.
      expect(minutesOn(plan, monday), [45, 45]);
      expect(plan.tasks.fold(0, (s, t) => s + t.estimatedMinutes), 300);
      expect(plan.fits, isTrue);
      expectBreaksFit(plan, 2, 10);
    });

    test('without breaks the day is filled as before', () {
      final plan = generatePlan(
        PlannerInput(
          startDate: monday,
          goal: PlanGoal.keepUp,
          hoursPerDay: const WeeklyHours.everyDay(2),
          lectures: [lecture('l1', 0, minutes: 300)],
          sessionMinutes: 45,
        ),
      );
      expect(minutesOn(plan, monday), [45, 45, 30]);
    });

    test('the rest of a lecture shorter than the minimum block still fits', () {
      final plan = generatePlan(
        PlannerInput(
          startDate: monday,
          goal: PlanGoal.keepUp,
          hoursPerDay: const WeeklyHours.everyDay(2),
          lectures: [lecture('l1', 0, minutes: 100)],
          sessionMinutes: 45,
          breakMinutes: 10,
        ),
      );
      expect(minutesOn(plan, monday), [45, 45, 10]);
    });

    test('after studying today, the next block comes after a break', () {
      final plan = generatePlan(
        PlannerInput(
          startDate: monday,
          goal: PlanGoal.keepUp,
          hoursPerDay: const WeeklyHours.everyDay(1),
          lectures: [lecture('l1', 0, minutes: 300)],
          minutesUsedToday: 30,
          sessionMinutes: 45,
          breakMinutes: 10,
        ),
      );
      expect(minutesOn(plan, monday), [20]);
    });

    test('every goal keeps blocks and breaks within the hours', () {
      for (final goal in PlanGoal.values) {
        final plan = generatePlan(
          PlannerInput(
            startDate: monday,
            goal: goal,
            examDate: monday.addDays(10),
            targetDate: monday.addDays(4),
            hoursPerDay: const WeeklyHours.everyDay(2),
            lectures: [
              for (var i = 0; i < 5; i++) lecture('l$i', i, minutes: 70),
            ],
            dueCardCount: 30,
            sessionMinutes: 45,
            breakMinutes: 15,
            mix: StudyMix.moreCards,
          ),
        );
        expect(plan.tasks, isNotEmpty, reason: goal.value);
        expectBreaksFit(plan, 2, 15);
      }
    });

    test('revise: the mock exam keeps its time on the last day', () {
      final plan = generatePlan(
        PlannerInput(
          startDate: monday,
          goal: PlanGoal.revise,
          targetDate: monday.addDays(2),
          hoursPerDay: const WeeklyHours.everyDay(2),
          lectures: [for (var i = 0; i < 6; i++) lecture('l$i', i)],
          breakMinutes: 10,
        ),
      );
      final last = plan.tasks.where((t) => t.date == monday.addDays(2));
      expect(
        last
            .where((t) => t.type == PlanTaskType.mockExam)
            .single
            .estimatedMinutes,
        90,
      );
      expectBreaksFit(plan, 2, 10);
    });
  });

  group('task order', () {
    final lectures = [
      lecture('untested', 0),
      lecture('weak', 1, score: 0.4, strength: LectureStrength.weak),
      lecture('strong', 2, score: 0.9, strength: LectureStrength.strong),
      lecture('half', 3, score: 0.5),
    ];

    List<String> learnOrder(TaskOrder order) {
      final plan = generatePlan(
        PlannerInput(
          startDate: monday,
          goal: PlanGoal.catchUp,
          hoursPerDay: const WeeklyHours.everyDay(8),
          lectures: lectures,
          taskOrder: order,
        ),
      );
      return [
        for (final t in plan.tasks)
          if (t.type == PlanTaskType.learnLecture) t.lectureId!,
      ];
    }

    test('course order by default', () {
      expect(learnOrder(TaskOrder.courseOrder), [
        'untested',
        'weak',
        'strong',
        'half',
      ]);
    });

    test('hardest first: weak, then low scores, untested, strong last', () {
      expect(learnOrder(TaskOrder.hardestFirst), [
        'weak',
        'half',
        'untested',
        'strong',
      ]);
    });
  });

  group('study mix', () {
    PlannerInput exam(StudyMix mix) => PlannerInput(
      startDate: monday,
      examDate: monday.addDays(20),
      hoursPerDay: const WeeklyHours.everyDay(3),
      lectures: [for (var i = 0; i < 4; i++) lecture('l$i', i)],
      mix: mix,
    );

    CalendarDate firstReviewDay(GeneratedPlan plan) => plan.tasks
        .where((t) => t.phase == PlanPhase.review)
        .map((t) => t.date)
        .reduce((a, b) => a.compareTo(b) <= 0 ? a : b);

    test('more quizzes: the review phase starts earlier', () {
      // 20 days: balanced = 12 learn days, 6 review, 2 final; more_quizzes = 10, 8, 2.
      expect(
        firstReviewDay(generatePlan(exam(StudyMix.balanced))),
        monday.addDays(12),
      );
      expect(
        firstReviewDay(generatePlan(exam(StudyMix.moreQuizzes))),
        monday.addDays(10),
      );
    });

    test('more cards: a flashcard block on every review day, first thing', () {
      final plan = generatePlan(exam(StudyMix.moreCards));
      for (var d = 12; d < 18; d++) {
        final day = plan.tasks.where((t) => t.date == monday.addDays(d));
        expect(day.first.type, PlanTaskType.reviewCards);
        expect(day.first.cardCount, isNull);
        expect(day.first.estimatedMinutes, cardBlockMinutes);
      }
      final balanced = generatePlan(exam(StudyMix.balanced));
      expect(
        balanced.tasks.where((t) => t.type == PlanTaskType.reviewCards),
        isEmpty,
      );
    });

    test(
      'more cards in keep_up: after the learning, never a second one today',
      () {
        final plan = generatePlan(
          PlannerInput(
            startDate: monday,
            goal: PlanGoal.keepUp,
            hoursPerDay: const WeeklyHours.everyDay(1),
            lectures: [lecture('l1', 0, minutes: 100)],
            dueCardCount: 30,
            mix: StudyMix.moreCards,
          ),
        );
        final cards = plan.tasks.where(
          (t) => t.type == PlanTaskType.reviewCards,
        );
        expect(cards.where((t) => t.date == monday).single.cardCount, 30);
        // Day 1 learns the last 50 min, then cards; later days are cards only.
        expect(
          plan.tasks
              .where((t) => t.date == monday.addDays(1))
              .map((t) => t.type),
          [PlanTaskType.learnLecture, PlanTaskType.reviewCards],
        );
        expect(cards.length, keepUpDays);
        expect(plan.fits, isTrue);
      },
    );

    test('more cards in an open catch-up: only while there is learning', () {
      final plan = generatePlan(
        PlannerInput(
          startDate: monday,
          goal: PlanGoal.catchUp,
          hoursPerDay: const WeeklyHours.everyDay(1),
          lectures: [lecture('l1', 0, minutes: 100)],
          mix: StudyMix.moreCards,
        ),
      );
      // Learning ends on day 1 (60 + 40 min); its card block follows, nothing after.
      final last = plan.tasks
          .map((t) => t.date)
          .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
      expect(last, monday.addDays(1));
      expect(
        plan.tasks.where((t) => t.type == PlanTaskType.reviewCards).single.date,
        monday.addDays(1),
      );
    });
  });
}
