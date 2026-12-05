import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/planner/planner.dart';

void main() {
  final monday = CalendarDate(2026, 12, 7);

  List<PlannerLecture> lectures(int n, {int minutes = 60}) => [
    for (var i = 0; i < n; i++)
      PlannerLecture(id: 'l$i', orderIndex: i, estimatedMinutes: minutes),
  ];

  GeneratedPlan plan({
    int days = 10,
    double hours = 2,
    WeeklyHours? week,
    List<PlannerLecture>? lectureList,
    int due = 0,
    CalendarDate? start,
  }) {
    final s = start ?? monday;
    return generatePlan(
      PlannerInput(
        startDate: s,
        examDate: s.addDays(days),
        hoursPerDay: week ?? WeeklyHours.everyDay(hours),
        lectures: lectureList ?? lectures(3),
        dueCardCount: due,
      ),
    );
  }

  Iterable<PlannedTask> ofType(GeneratedPlan p, PlanTaskType t) =>
      p.tasks.where((x) => x.type == t);

  int minutesOn(GeneratedPlan p, CalendarDate d) => p.tasks
      .where((t) => t.date == d)
      .fold(0, (sum, t) => sum + t.estimatedMinutes);

  group('phases', () {
    test('10 days: learn first, review ~30%, final ~10%', () {
      final p = plan(days: 10, hours: 2, lectureList: lectures(3));
      expect(p.fits, isTrue);
      // Learning is done early; review days are 6-8, the final day is 9.
      final learn = ofType(p, PlanTaskType.learnLecture).toList();
      expect(learn.map((t) => t.lectureId), ['l0', 'l1', 'l2']);
      // 2 h a day: two 60-minute lectures on day 1, the third on day 2.
      expect(learn.map((t) => t.date), [monday, monday, monday.addDays(1)]);
      expect(learn.every((t) => t.phase == PlanPhase.learn), isTrue);
      final quizDays = ofType(p, PlanTaskType.quiz).map((t) => t.date).toSet();
      expect(quizDays, {
        monday.addDays(6),
        monday.addDays(7),
        monday.addDays(8),
      });
      final mock = ofType(p, PlanTaskType.mockExam).single;
      expect(mock.date, monday.addDays(9));
      expect(mock.estimatedMinutes, mockExamMinutes);
      expect(mock.phase, PlanPhase.finalPhase);
      expect(mock.lectureId, isNull, reason: 'whole-course mock exam');
    });

    test('a lecture longer than a day is split over days', () {
      final p = plan(
        days: 10,
        hours: 1,
        lectureList: [
          const PlannerLecture(id: 'big', orderIndex: 0, estimatedMinutes: 150),
        ],
      );
      final learn = ofType(p, PlanTaskType.learnLecture).toList();
      expect(learn.map((t) => t.estimatedMinutes), [60, 60, 30]);
      expect(learn.map((t) => t.date), [
        monday,
        monday.addDays(1),
        monday.addDays(2),
      ]);
    });

    test('no day is planned beyond its available hours (except due cards)', () {
      final p = plan(
        days: 14,
        hours: 1.5,
        lectureList: lectures(8, minutes: 70),
      );
      for (var i = 0; i < 14; i++) {
        expect(minutesOn(p, monday.addDays(i)), lessThanOrEqualTo(90));
      }
    });

    test(
      'review covers the weakest lectures first; untested before tested',
      () {
        final p = plan(
          days: 10,
          hours: 0.5, // two quizzes per review day
          lectureList: const [
            PlannerLecture(
              id: 'strong',
              orderIndex: 0,
              estimatedMinutes: 10,
              quizScore: 0.9,
            ),
            PlannerLecture(
              id: 'weak',
              orderIndex: 1,
              estimatedMinutes: 10,
              quizScore: 0.3,
            ),
            PlannerLecture(id: 'never', orderIndex: 2, estimatedMinutes: 10),
          ],
        );
        final firstReviewDay = ofType(p, PlanTaskType.quiz).first.date;
        expect(
          ofType(
            p,
            PlanTaskType.quiz,
          ).where((t) => t.date == firstReviewDay).map((t) => t.lectureId),
          ['never', 'weak'],
        );
      },
    );

    test('same input, same plan', () {
      final a = plan(lectureList: lectures(5, minutes: 50), due: 30);
      final b = plan(lectureList: lectures(5, minutes: 50), due: 30);
      expect(
        a.tasks.map((t) => t.toString()),
        b.tasks.map((t) => t.toString()),
      );
    });

    test('tasks are sorted by date', () {
      final p = plan(days: 7, lectureList: lectures(4), due: 12);
      final dates = p.tasks.map((t) => t.date).toList();
      expect(dates, [...dates]..sort());
    });
  });

  group('inputs', () {
    test('unprocessed lectures count as 45 minutes', () {
      final p = plan(
        lectureList: const [PlannerLecture(id: 'new', orderIndex: 0)],
      );
      expect(ofType(p, PlanTaskType.learnLecture).single.estimatedMinutes, 45);
    });

    test('due cards today become a review_cards task, 20 s per card', () {
      final p = plan(due: 31);
      final cards = ofType(p, PlanTaskType.reviewCards).single;
      expect(cards.date, monday);
      expect(cards.cardCount, 31);
      expect(cards.estimatedMinutes, 11); // 31 * 20 s = 10.3 min, rounded up
      expect(p.tasks.first.type, PlanTaskType.reviewCards);
    });

    test('hours follow the weekday: weekends only', () {
      final p = plan(
        days: 14,
        week: const WeeklyHours(sat: 4, sun: 4),
        lectureList: lectures(2),
      );
      expect(
        p.tasks.every(
          (t) =>
              t.date.weekday == DateTime.saturday ||
              t.date.weekday == DateTime.sunday,
        ),
        isTrue,
      );
      expect(p.fits, isTrue);
    });
  });

  group('progress (replanning)', () {
    test('a missed day reflows: the next day plans what is left', () {
      final before = plan(days: 10, hours: 1, lectureList: lectures(3));
      expect(ofType(before, PlanTaskType.learnLecture).first.date, monday);

      // Monday was missed: replan from Tuesday with nothing done.
      final after = plan(
        start: monday.addDays(1),
        days: 9,
        hours: 1,
        lectureList: lectures(3),
      );
      expect(after.tasks.first.date, monday.addDays(1));
      expect(
        ofType(
          after,
          PlanTaskType.learnLecture,
        ).fold<int>(0, (s, t) => s + t.estimatedMinutes),
        180,
      );
      expect(after.fits, isTrue);
    });

    test('time already spent today is not planned again today', () {
      final p = generatePlan(
        PlannerInput(
          startDate: monday,
          examDate: monday.addDays(10),
          hoursPerDay: const WeeklyHours.everyDay(2),
          lectures: lectures(3),
          minutesUsedToday: 90,
        ),
      );
      expect(minutesOn(p, monday), 30);
    });

    test('minutes already studied are not planned again', () {
      final p = plan(
        lectureList: const [
          PlannerLecture(
            id: 'a',
            orderIndex: 0,
            estimatedMinutes: 60,
            minutesDone: 60,
          ),
          PlannerLecture(
            id: 'b',
            orderIndex: 1,
            estimatedMinutes: 60,
            minutesDone: 20,
          ),
          PlannerLecture(
            id: 'c',
            orderIndex: 2,
            estimatedMinutes: 60,
            minutesDone: 90,
          ),
        ],
      );
      final learn = ofType(p, PlanTaskType.learnLecture).toList();
      expect(learn.single.lectureId, 'b');
      expect(learn.single.estimatedMinutes, 40);
      // Learned lectures are still reviewed.
      expect(ofType(p, PlanTaskType.quiz).map((t) => t.lectureId).toSet(), {
        'a',
        'b',
        'c',
      });
    });
  });

  group('edge cases', () {
    test(
      'exam tomorrow: one day, phases collapse, still fits when there is time',
      () {
        final p = plan(days: 1, hours: 4, lectureList: lectures(2));
        expect(p.fits, isTrue);
        expect(p.tasks.every((t) => t.date == monday), isTrue);
        expect(ofType(p, PlanTaskType.learnLecture), hasLength(2));
        expect(ofType(p, PlanTaskType.quiz), hasLength(2));
        expect(ofType(p, PlanTaskType.mockExam), hasLength(1));
        expect(minutesOn(p, monday), lessThanOrEqualTo(240));
      },
    );

    test('exam tomorrow without enough time: does not fit, says how much is needed', () {
      final p = plan(
        days: 1,
        hours: 1,
        lectureList: lectures(3),
      ); // 180 learn + 45 quiz + 60 mock
      expect(p.fits, isFalse);
      expect(p.requiredHoursPerDay, 5.0); // 285 min -> 4.75 h -> 5.0
      expect(minutesOn(p, monday), 60);
    });

    test('exam today or in the past: nothing planned, does not fit', () {
      for (final days in [0, -3]) {
        final p = plan(days: days, lectureList: lectures(1));
        expect(p.tasks, isEmpty);
        expect(p.fits, isFalse);
        expect(p.requiredHoursPerDay, 2.5); // 60 + 15 + 60 = 135 min in one go
      }
    });

    test('no lectures: fits, only due cards', () {
      final p = plan(lectureList: const [], due: 10);
      expect(p.fits, isTrue);
      expect(p.tasks.single.type, PlanTaskType.reviewCards);
      expect(p.requiredHoursPerDay, 0.5);
    });

    test('no lectures and no cards: an empty plan that fits', () {
      final p = plan(lectureList: const []);
      expect(p.fits, isTrue);
      expect(p.tasks, isEmpty);
      expect(p.requiredHoursPerDay, 0);
    });

    test(
      '0 hours every day: nothing planned except due cards, does not fit',
      () {
        final p = plan(hours: 0, lectureList: lectures(2), due: 6);
        expect(p.fits, isFalse);
        expect(p.tasks.single.type, PlanTaskType.reviewCards);
        expect(p.requiredHoursPerDay, greaterThan(0));
      },
    );

    test('does not fit: learning spills into review days before giving up', () {
      final p = plan(
        days: 10,
        hours: 1,
        lectureList: lectures(12),
      ); // 720 min, 600 available
      expect(p.fits, isFalse);
      final learnDays = ofType(
        p,
        PlanTaskType.learnLecture,
      ).map((t) => t.date).toSet();
      expect(learnDays, hasLength(10));
      // (720 + 12*15 + 60) / 10 days = 96 min/day = 1.6 h -> 2.0
      expect(p.requiredHoursPerDay, 2.0);
    });

    test('negative or huge inputs are clamped', () {
      final p = plan(
        days: 2,
        week: const WeeklyHours.everyDay(40),
        lectureList: const [
          PlannerLecture(
            id: 'a',
            orderIndex: 0,
            estimatedMinutes: 30,
            minutesDone: -5,
          ),
        ],
        due: -4,
      );
      expect(ofType(p, PlanTaskType.reviewCards), isEmpty);
      expect(ofType(p, PlanTaskType.learnLecture).single.estimatedMinutes, 30);
      expect(minutesOn(p, monday), lessThanOrEqualTo(16 * 60));
    });
  });

  group('CalendarDate', () {
    test('formats and parses YYYY-MM-DD', () {
      expect(CalendarDate(2027, 1, 5).toString(), '2027-01-05');
      expect(CalendarDate.parse('2027-01-20'), CalendarDate(2027, 1, 20));
    });

    test('adds days across month, year and DST boundaries', () {
      expect(CalendarDate(2026, 12, 31).addDays(1), CalendarDate(2027, 1, 1));
      expect(CalendarDate(2027, 3, 27).addDays(2), CalendarDate(2027, 3, 29));
      expect(
        CalendarDate(2027, 10, 30).daysUntil(CalendarDate(2027, 11, 2)),
        3,
      );
    });
  });

  group('WeeklyHours', () {
    test('validation', () {
      expect(const WeeklyHours.everyDay(2).validate(), isNull);
      expect(const WeeklyHours(mon: 1.25).validate(), contains('0.5'));
      expect(const WeeklyHours(mon: 17).validate(), contains('16'));
      expect(const WeeklyHours(mon: -1).validate(), contains('16'));
      expect(const WeeklyHours().validate(), contains('at least one day'));
    });

    test('JSON matches contracts §2.11', () {
      final json = const WeeklyHours(mon: 2, sat: 4.5).toJson();
      expect(json.keys, ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']);
      expect(WeeklyHours.fromJson({...json, 'tue': 3}).tue, 3.0);
      expect(WeeklyHours.fromJson(const {}).validate(), isNotNull);
    });
  });
}
