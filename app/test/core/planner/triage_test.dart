import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/core/planner/triage.dart';

/// Triage when a plan's work doesn't fit (contracts §2.11, v10, issue #179 / #264).
void main() {
  final monday = CalendarDate(2026, 12, 7);

  PlannerLecture lecture(
    int i, {
    int minutes = 90,
    int done = 0,
    double? quiz,
  }) => PlannerLecture(
    id: 'l$i',
    orderIndex: i,
    estimatedMinutes: minutes,
    minutesDone: done,
    quizScore: quiz,
  );

  PlannerInput exam(
    List<PlannerLecture> lectures, {
    int days = 4,
    double hours = 1,
  }) => PlannerInput(
    startDate: monday,
    examDate: monday.addDays(days),
    hoursPerDay: WeeklyHours.everyDay(hours),
    lectures: lectures,
  );

  List<String> ids(TriagedPlan t) => [
    for (final d in t.dropped)
      '${d.fields['lecture_id']}:${d.fields['reason']}',
  ];

  test('a plan that fits drops nothing', () {
    final t = generateWithTriage(
      exam([lecture(0, minutes: 30)], days: 10, hours: 3),
      facts: {'l0': const TriageFacts(hasExamTopics: false)},
    );
    expect(t.plan.fits, isTrue);
    expect(t.dropped, isEmpty);
  });

  test('drops in contract order until it fits', () {
    final lectures = [for (var i = 0; i < 6; i++) lecture(i, quiz: 0.5)];
    final facts = {
      'l0': const TriageFacts(), // has topics, normal: never a candidate
      'l1': const TriageFacts(strength: LectureStrength.strong), // group 3
      'l2': const TriageFacts(hasExamTopics: false), // low_yield
      'l3': const TriageFacts(
        strength: LectureStrength.strong,
        hasExamTopics: false,
      ), // first
      'l4': const TriageFacts(hasExamTopics: false), // low_yield
      'l5': const TriageFacts(),
    };
    final full = generatePlan(exam(lectures, days: 30));
    expect(full.fits, isTrue, reason: 'sanity: enough time with 30 days');

    final t = generateWithTriage(exam(lectures), facts: facts);
    final order = ['l3:strong', 'l2:low_yield', 'l4:low_yield', 'l1:strong'];
    // Whatever was dropped is a prefix of the contract order.
    expect(order.take(t.dropped.length).toList(), ids(t));
    expect(t.dropped, isNotEmpty);
    for (final d in t.dropped) {
      expect(d.code, 'dropped');
    }
  });

  test('weak, pinned and learned lectures are never dropped', () {
    final lectures = [
      lecture(0),
      lecture(1),
      lecture(2, done: 90),
      for (var i = 3; i < 8; i++) lecture(i),
    ];
    final t = generateWithTriage(
      exam(lectures, days: 2, hours: 1),
      facts: {
        for (final l in lectures) l.id: const TriageFacts(hasExamTopics: false),
        'l0': const TriageFacts(
          strength: LectureStrength.weak,
          hasExamTopics: false,
        ),
      },
      pinned: {'l1'},
    );
    final out = {for (final d in t.dropped) d.fields['lecture_id']};
    expect(out, isNot(contains('l0')));
    expect(out, isNot(contains('l1')));
    expect(out, isNot(contains('l2')));
    // Hopeless: every candidate dropped and it still doesn't fit.
    expect(out, {'l3', 'l4', 'l5', 'l6', 'l7'});
    expect(t.plan.fits, isFalse);
  });

  test('within a group the highest quiz score goes first', () {
    final lectures = [
      lecture(0, quiz: 0.9),
      lecture(1, quiz: 0.95),
      for (var i = 2; i < 6; i++) lecture(i),
    ];
    final t = generateWithTriage(
      exam(lectures),
      facts: {
        'l0': const TriageFacts(strength: LectureStrength.strong),
        'l1': const TriageFacts(strength: LectureStrength.strong),
      },
    );
    expect(ids(t).first, 'l1:strong');
  });

  test('plans without an end date are not triaged', () {
    final lectures = [for (var i = 0; i < 20; i++) lecture(i)];
    final t = generateWithTriage(
      PlannerInput(
        startDate: monday,
        goal: PlanGoal.keepUp,
        hoursPerDay: const WeeklyHours.everyDay(0.5),
        lectures: lectures,
      ),
      facts: {
        for (final l in lectures) l.id: const TriageFacts(hasExamTopics: false),
      },
    );
    expect(t.dropped, isEmpty);
  });

  test('dropped lectures have no tasks', () {
    final lectures = [for (var i = 0; i < 6; i++) lecture(i)];
    final t = generateWithTriage(
      exam(lectures),
      facts: {
        for (final l in lectures) l.id: const TriageFacts(hasExamTopics: false),
      },
    );
    final out = {for (final d in t.dropped) d.fields['lecture_id']};
    expect(out, isNotEmpty);
    expect(t.plan.tasks.where((x) => out.contains(x.lectureId)), isEmpty);
  });
}
