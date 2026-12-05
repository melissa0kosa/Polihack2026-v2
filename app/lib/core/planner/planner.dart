import 'dart:math';

/// Study-plan generator (issue #17, contracts §2.11 / §2.12).
///
/// A pure, deterministic function: the same input always gives the same plan. It is meant to be
/// re-run from real progress (minutes already studied, quiz scores, due cards) every day and
/// whenever the inputs change, so a missed day simply reflows into the remaining days.
///
/// How a plan is built, for the days from `startDate` up to the day before `examDate`:
///
/// 1. **Due cards today**: one `review_cards` task for today's FSRS-due cards.
/// 2. **Learn** (~60% of the days): `learn_lecture` tasks in lecture order. A lecture may be split
///    over several days. If the learn days are full, learning spills into later days: learning
///    everything matters more than reviewing.
/// 3. **Review** (~30%): `quiz` tasks, weakest lectures first (lowest quiz score, untested ones
///    first), each lecture at most once per day, until the day's time is used.
/// 4. **Final** (~10%, at least 1 day when there are 2 or more days): a whole-course `mock_exam`.
///
/// With very few days the phases collapse: anything that did not fit its phase (a lecture's
/// review quiz, the mock exam) is placed on the latest day that still has time.
///
/// The plan **fits** when every lecture is learned, quizzed once and there is a mock exam.
/// `requiredHoursPerDay` is the average a day would need to cover all of it.

/// Study time of a lecture the worker has not processed yet (contracts §2.3).
const unprocessedLectureMinutes = 45;

/// Time per due flashcard.
const secondsPerCard = 20;

/// One lecture quiz in the review phase.
const quizMinutes = 15;

/// Longest whole-course mock exam.
const mockExamMinutes = 90;

/// Shortest slot worth a mock exam.
const minMockExamMinutes = 30;

/// A calendar date in the user's local calendar (contracts §1: `YYYY-MM-DD`), without time.
class CalendarDate implements Comparable<CalendarDate> {
  CalendarDate(int year, int month, int day)
    : _utc = DateTime.utc(year, month, day);

  CalendarDate._(this._utc);

  /// The local calendar day of [time].
  factory CalendarDate.of(DateTime time) =>
      CalendarDate(time.year, time.month, time.day);

  /// Parses `YYYY-MM-DD`.
  factory CalendarDate.parse(String text) {
    final t = DateTime.parse(text);
    return CalendarDate(t.year, t.month, t.day);
  }

  final DateTime _utc;

  int get year => _utc.year;
  int get month => _utc.month;
  int get day => _utc.day;

  /// 1 = Monday … 7 = Sunday.
  int get weekday => _utc.weekday;

  CalendarDate addDays(int days) =>
      CalendarDate._(DateTime.utc(year, month, day + days));

  /// Whole days from this date to [other] (negative when [other] is earlier).
  int daysUntil(CalendarDate other) => other._utc.difference(_utc).inDays;

  @override
  int compareTo(CalendarDate other) => _utc.compareTo(other._utc);

  @override
  bool operator ==(Object other) => other is CalendarDate && other._utc == _utc;

  @override
  int get hashCode => _utc.hashCode;

  /// `YYYY-MM-DD`.
  @override
  String toString() =>
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}'
      '-${day.toString().padLeft(2, '0')}';
}

/// Study hours per weekday (contracts §2.11 `hours_per_day`): 0–16 in steps of 0.5.
class WeeklyHours {
  const WeeklyHours({
    this.mon = 0,
    this.tue = 0,
    this.wed = 0,
    this.thu = 0,
    this.fri = 0,
    this.sat = 0,
    this.sun = 0,
  });

  /// The same hours every day.
  const WeeklyHours.everyDay(double hours)
    : this(
        mon: hours,
        tue: hours,
        wed: hours,
        thu: hours,
        fri: hours,
        sat: hours,
        sun: hours,
      );

  factory WeeklyHours.fromJson(Map<String, Object?> json) {
    double h(String key) => ((json[key] as num?) ?? 0).toDouble();
    return WeeklyHours(
      mon: h('mon'),
      tue: h('tue'),
      wed: h('wed'),
      thu: h('thu'),
      fri: h('fri'),
      sat: h('sat'),
      sun: h('sun'),
    );
  }

  final double mon, tue, wed, thu, fri, sat, sun;

  /// Hours for a weekday (1 = Monday … 7 = Sunday).
  double forWeekday(int weekday) => switch (weekday) {
    DateTime.monday => mon,
    DateTime.tuesday => tue,
    DateTime.wednesday => wed,
    DateTime.thursday => thu,
    DateTime.friday => fri,
    DateTime.saturday => sat,
    _ => sun,
  };

  /// Null when valid, otherwise why not (for the input form, #12).
  String? validate() {
    final all = [mon, tue, wed, thu, fri, sat, sun];
    if (all.any((h) => h.isNaN || h < 0 || h > 16)) {
      return 'Hours per day must be between 0 and 16.';
    }
    if (all.any((h) => (h * 2) != (h * 2).roundToDouble())) {
      return 'Hours per day must be in steps of 0.5.';
    }
    if (all.every((h) => h == 0)) return 'Add study time on at least one day.';
    return null;
  }

  Map<String, Object?> toJson() => {
    'mon': mon,
    'tue': tue,
    'wed': wed,
    'thu': thu,
    'fri': fri,
    'sat': sat,
    'sun': sun,
  };
}

/// A lecture as the planner sees it.
class PlannerLecture {
  const PlannerLecture({
    required this.id,
    required this.orderIndex,
    this.estimatedMinutes,
    this.minutesDone = 0,
    this.quizScore,
  });

  final String id;
  final int orderIndex;

  /// From the worker; null until processed ([unprocessedLectureMinutes] is used).
  final int? estimatedMinutes;

  /// Learning time already done (from finished `learn_lecture` tasks).
  final int minutesDone;

  /// Recent quiz accuracy 0.0–1.0, or null when never quizzed.
  final double? quizScore;

  int get remainingMinutes => max(
    0,
    (estimatedMinutes ?? unprocessedLectureMinutes) - max(0, minutesDone),
  );
}

class PlannerInput {
  const PlannerInput({
    required this.startDate,
    required this.examDate,
    required this.hoursPerDay,
    required this.lectures,
    this.dueCardCount = 0,
    this.minutesUsedToday = 0,
  });

  /// Usually today.
  final CalendarDate startDate;
  final CalendarDate examDate;
  final WeeklyHours hoursPerDay;
  final List<PlannerLecture> lectures;

  /// FSRS cards due today.
  final int dueCardCount;

  /// Study time already spent on [startDate] (finished tasks), so a re-plan during the day
  /// does not plan the full day again.
  final int minutesUsedToday;
}

/// Contract enum `StudyTask.phase`.
enum PlanPhase {
  learn('learn'),
  review('review'),
  finalPhase('final');

  const PlanPhase(this.value);
  final String value;
}

/// Contract enum `StudyTask.type`.
enum PlanTaskType {
  learnLecture('learn_lecture'),
  reviewCards('review_cards'),
  quiz('quiz'),
  mockExam('mock_exam');

  const PlanTaskType(this.value);
  final String value;
}

/// A task in a generated plan (contracts §2.12 without ids and sync columns).
class PlannedTask {
  const PlannedTask({
    required this.date,
    required this.phase,
    required this.type,
    required this.estimatedMinutes,
    this.lectureId,
    this.cardCount,
  });

  final CalendarDate date;
  final PlanPhase phase;
  final PlanTaskType type;
  final int estimatedMinutes;
  final String? lectureId;
  final int? cardCount;

  @override
  String toString() =>
      '$date ${type.value}${lectureId == null ? '' : ' $lectureId'} ${estimatedMinutes}min';
}

class GeneratedPlan {
  const GeneratedPlan({
    required this.fits,
    required this.requiredHoursPerDay,
    required this.tasks,
  });

  /// False when the material does not fit the available time (or the exam date has passed).
  final bool fits;

  /// Average hours per study day needed to cover everything, rounded up to 0.5.
  final double requiredHoursPerDay;

  /// Sorted by date.
  final List<PlannedTask> tasks;
}

GeneratedPlan generatePlan(PlannerInput input) {
  final days = input.startDate.daysUntil(
    input.examDate,
  ); // exam day itself is not planned
  final lectures = [...input.lectures]
    ..sort((a, b) {
      final byOrder = a.orderIndex.compareTo(b.orderIndex);
      return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
    });
  final cardMinutes = (max(0, input.dueCardCount) * secondsPerCard / 60).ceil();
  final learnNeed = lectures.fold<int>(0, (sum, l) => sum + l.remainingMinutes);
  final totalNeed =
      learnNeed +
      cardMinutes +
      (lectures.isEmpty ? 0 : lectures.length * quizMinutes + 60);

  if (days <= 0) {
    // The exam is today or has passed: nothing can be planned.
    return GeneratedPlan(
      fits: false,
      requiredHoursPerDay: _roundUpToHalf(totalNeed / 60),
      tasks: const [],
    );
  }

  final dates = [for (var i = 0; i < days; i++) input.startDate.addDays(i)];
  final free = [
    for (final d in dates)
      (input.hoursPerDay.forWeekday(d.weekday).clamp(0, 16) * 60).floor(),
  ];
  free[0] = max(0, free[0] - max(0, input.minutesUsedToday));
  final finalDays = days >= 2 ? max(1, (days * 0.1).round()) : 0;
  final reviewDays = days >= 3 ? (days * 0.3).round() : 0;
  final learnDays = days - finalDays - reviewDays;

  final tasks = <PlannedTask>[];
  void add(
    int day,
    PlanPhase phase,
    PlanTaskType type,
    int minutes, {
    String? lectureId,
    int? cardCount,
  }) {
    tasks.add(
      PlannedTask(
        date: dates[day],
        phase: phase,
        type: type,
        estimatedMinutes: minutes,
        lectureId: lectureId,
        cardCount: cardCount,
      ),
    );
    free[day] = max(0, free[day] - minutes);
  }

  PlanPhase phaseOf(int day) => day < learnDays
      ? PlanPhase.learn
      : day < learnDays + reviewDays
      ? PlanPhase.review
      : PlanPhase.finalPhase;

  // 1. Cards due today.
  if (cardMinutes > 0) {
    add(
      0,
      phaseOf(0),
      PlanTaskType.reviewCards,
      cardMinutes,
      cardCount: input.dueCardCount,
    );
  }

  // 2. Learn, in lecture order, spilling into later days when needed.
  var allLearned = true;
  var day = 0;
  for (final lecture in lectures) {
    var left = lecture.remainingMinutes;
    while (left > 0) {
      while (day < days && free[day] == 0) {
        day++;
      }
      if (day >= days) break;
      final minutes = min(left, free[day]);
      add(
        day,
        PlanPhase.learn,
        PlanTaskType.learnLecture,
        minutes,
        lectureId: lecture.id,
      );
      left -= minutes;
    }
    if (left > 0) allLearned = false;
  }

  // 3. Review: weakest lectures first, at most once per lecture per day.
  final byWeakness = [...lectures]
    ..sort((a, b) {
      final byScore = (a.quizScore ?? -1).compareTo(b.quizScore ?? -1);
      return byScore != 0 ? byScore : a.orderIndex.compareTo(b.orderIndex);
    });
  final quizzed = <String>{};
  var next = 0;
  for (var d = learnDays; d < learnDays + reviewDays; d++) {
    for (var n = 0; n < byWeakness.length && free[d] >= quizMinutes; n++) {
      final lecture = byWeakness[next % byWeakness.length];
      next++;
      add(
        d,
        PlanPhase.review,
        PlanTaskType.quiz,
        quizMinutes,
        lectureId: lecture.id,
      );
      quizzed.add(lecture.id);
    }
  }

  // 4. Final: a mock exam on each final day.
  var hasMock = false;
  if (lectures.isNotEmpty) {
    for (var d = days - finalDays; d < days; d++) {
      if (free[d] >= minMockExamMinutes) {
        add(
          d,
          PlanPhase.finalPhase,
          PlanTaskType.mockExam,
          min(free[d], mockExamMinutes),
        );
        hasMock = true;
      }
    }
  }

  // Few days: place what did not fit its phase on the latest day that still has time.
  int? latestWith(int minutes) {
    for (var d = days - 1; d >= 0; d--) {
      if (free[d] >= minutes) return d;
    }
    return null;
  }

  for (final lecture in byWeakness.where((l) => !quizzed.contains(l.id))) {
    final d = latestWith(quizMinutes);
    if (d == null) break;
    add(
      d,
      PlanPhase.review,
      PlanTaskType.quiz,
      quizMinutes,
      lectureId: lecture.id,
    );
    quizzed.add(lecture.id);
  }
  if (lectures.isNotEmpty && !hasMock) {
    final d = latestWith(minMockExamMinutes);
    if (d != null) {
      add(
        d,
        PlanPhase.finalPhase,
        PlanTaskType.mockExam,
        min(free[d], mockExamMinutes),
      );
      hasMock = true;
    }
  }

  final fits =
      allLearned &&
      quizzed.length == lectures.length &&
      (lectures.isEmpty || hasMock);
  // By date; within a day in the order added (List.sort is not stable, so sort indexes).
  final order = {for (final (i, d) in dates.indexed) d: i};
  final indexes = List.generate(tasks.length, (i) => i)
    ..sort((a, b) {
      final byDay = order[tasks[a].date]!.compareTo(order[tasks[b].date]!);
      return byDay != 0 ? byDay : a.compareTo(b);
    });
  return GeneratedPlan(
    fits: fits,
    requiredHoursPerDay: _roundUpToHalf(totalNeed / days / 60),
    tasks: List.unmodifiable([for (final i in indexes) tasks[i]]),
  );
}

double _roundUpToHalf(double hours) => (hours * 2).ceil() / 2;
