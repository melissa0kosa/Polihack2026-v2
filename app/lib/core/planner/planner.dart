import 'dart:math';

import 'activity.dart' show LectureStrength, StudyMix, TaskOrder;

export 'activity.dart' show LectureStrength, StudyMix, TaskOrder;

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
///
/// That is the `exam` goal. The other goals (contracts §2.11, v4) reuse the same task types:
///
/// - **catch_up**: due cards today, then the lectures not learned yet in course order, from today
///   through `targetDate` (or, without one, until everything is learned, at most
///   [openCatchUpDays] days). Fits when everything is learned in time.
/// - **keep_up**: due cards today and the lectures not learned yet within a rolling week
///   ([keepUpDays] days; the plan is regenerated daily, so each new lecture is planned in the
///   week it appears). Fits when that week's new material fits.
/// - **revise**: due cards today, then quizzes on the weakest lectures every day (each lecture at
///   most once a day), through `targetDate` (or [openReviseDays] days), with a mock exam on the
///   last day when there is a target. No learning. Fits when every lecture gets a quiz (and the
///   mock exam, with a target).
///
/// Personalisation (contracts §2.15, issue #174), applied to every goal:
///
/// - **pace**: [PlannerInput.pace] scales the learning still to do.
/// - **blocks**: with [PlannerInput.sessionMinutes], no single task is longer than one block; a
///   lecture that needs more on a day gets several tasks that day.
/// - **weak / strong lectures** ([PlannerLecture.strength]): in review rounds a weak lecture
///   comes up twice as often (still at most once a day), a strong one only until it was quizzed
///   once. An AI weight ([PlannerLecture.reviewWeight]) can move a lecture either way.
/// - **breaks** ([PlannerInput.breakMinutes]): a break before every block of a day but the
///   first, taken from that day's hours. After a break, a block is at least [minBlockMinutes]
///   (or what is left of the lecture), so a day never ends in a few-minute scrap.
/// - **order** ([PlannerInput.taskOrder]): `hardest_first` learns weak lectures first, then
///   untested and low-scoring ones, strong ones last; `course_order` keeps the lecture order.
/// - **mix** ([PlannerInput.mix]): `more_quizzes` gives the exam's review phase ~40% of the
///   days instead of ~30% (learn ~50%). `more_cards` adds a [cardBlockMinutes] flashcard review
///   (`review_cards` without `card_count`: the cards due that day) on every day after today:
///   before the quizzes on review days (exam, revise), after the learning otherwise.
///
/// Rest days and skipped weekdays are applied to the hours before they get here
/// (`effectiveHours` in activity.dart).
///
/// **Break dates** ([PlannerInput.breakDates], contracts §2.15 v10): nothing is planned on
/// them. The hours they would have had move to the window's other study days, each getting at
/// most [maxBreakExtra] more than its own hours; [GeneratedPlan.breakDateMinutes] says how many
/// minutes each break date moved.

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

/// A day takes at most this share of its own hours on top, for work moved off break dates
/// (contracts §2.15: "at most +50% on a day").
const maxBreakExtra = 0.5;

/// Days a `keep_up` plan covers (it is regenerated daily).
const keepUpDays = 7;

/// Longest `catch_up` plan without a target date.
const openCatchUpDays = 90;

/// Days a `revise` plan covers without a target date.
const openReviseDays = 14;

/// An AI weight at or above this reviews a lecture like a weak one.
const moreReviewWeight = 1.5;

/// An AI weight at or below this reviews a lecture like a strong one.
const lessReviewWeight = 0.7;

/// Shortest block after a break, unless less of the lecture is left.
const minBlockMinutes = 15;

/// A daily flashcard block with `mix = more_cards`.
const cardBlockMinutes = 20;

/// Shortest daily flashcard block worth planning.
const minCardBlockMinutes = 10;

/// Contract enum `StudyPlan.goal` (§2.11, v4).
enum PlanGoal {
  exam('exam'),
  catchUp('catch_up'),
  keepUp('keep_up'),
  revise('revise');

  const PlanGoal(this.value);
  final String value;

  /// Parses a stored goal. An unknown or missing value is `exam` when the plan has an exam
  /// date, otherwise `keep_up`, the safest goal without a deadline.
  static PlanGoal parse(String? value, {required bool hasExamDate}) {
    for (final goal in values) {
      if (goal.value == value) return goal;
    }
    return hasExamDate ? exam : keepUp;
  }
}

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
    this.strength = LectureStrength.normal,
    this.reviewWeight = 1.0,
  });

  final String id;
  final int orderIndex;

  /// From the worker; null until processed ([unprocessedLectureMinutes] is used).
  final int? estimatedMinutes;

  /// Learning time already done (from finished `learn_lecture` tasks).
  final int minutesDone;

  /// Recent quiz accuracy 0.0–1.0, or null when never quizzed.
  final double? quizScore;

  /// Weak lectures get more review, strong ones less (contracts §2.15).
  final LectureStrength strength;

  /// An AI weight from `POST /v1/plan/advice` (`ai_weight`, 0.5–2.0, #174). At
  /// [moreReviewWeight] or above the lecture is reviewed like a weak one, at
  /// [lessReviewWeight] or below like a strong one, whatever [strength] says.
  final double reviewWeight;

  bool get _extraReview =>
      reviewWeight >= moreReviewWeight ||
      (strength == LectureStrength.weak && reviewWeight > lessReviewWeight);

  bool get _onceOnly =>
      reviewWeight <= lessReviewWeight ||
      (strength == LectureStrength.strong && reviewWeight < moreReviewWeight);

  int get remainingMinutes => max(
    0,
    (estimatedMinutes ?? unprocessedLectureMinutes) - max(0, minutesDone),
  );
}

class PlannerInput {
  const PlannerInput({
    required this.startDate,
    this.goal = PlanGoal.exam,
    this.examDate,
    this.targetDate,
    required this.hoursPerDay,
    required this.lectures,
    this.dueCardCount = 0,
    this.minutesUsedToday = 0,
    this.pace = 1.0,
    this.sessionMinutes,
    this.breakMinutes = 0,
    this.taskOrder = TaskOrder.courseOrder,
    this.mix = StudyMix.balanced,
    this.breakDates = const {},
    this.dayMinutes = const {},
  }) : assert(pace > 0),
       assert(sessionMinutes == null || sessionMinutes > 0);

  /// Usually today.
  final CalendarDate startDate;
  final PlanGoal goal;

  /// For [PlanGoal.exam]; an exam goal without one is planned as [PlanGoal.keepUp].
  final CalendarDate? examDate;

  /// Optional "caught up by" / "revised by" date (inclusive) for catch_up and revise.
  final CalendarDate? targetDate;
  final WeeklyHours hoursPerDay;
  final List<PlannerLecture> lectures;

  /// FSRS cards due today.
  final int dueCardCount;

  /// Study time already spent on [startDate] (finished tasks), so a re-plan during the day
  /// does not plan the full day again.
  final int minutesUsedToday;

  /// Learning takes this many times the estimate (contracts §2.11 `pace`).
  final double pace;

  /// Longest single task (one study block); null = no limit.
  final int? sessionMinutes;

  /// Break before every block of a day but the first, taken from the day's hours.
  final int breakMinutes;

  /// The order lectures are learned in.
  final TaskOrder taskOrder;

  /// How review time is shared between quizzes and flashcards.
  final StudyMix mix;

  /// Specific days off (contracts §2.15 `break_dates`): nothing is planned on them.
  final Set<CalendarDate> breakDates;

  /// This plan's share of a date's study time, in minutes, when overlapping plans split the
  /// day (contracts §2.11 "Plans that overlap"). Replaces [hoursPerDay] on those dates.
  final Map<CalendarDate, int> dayMinutes;

  /// True when the plan must be done by a date: an exam with its date, or a catch_up / revise
  /// with a target date. Only such plans are triaged (§2.11).
  bool get hasEndDate =>
      (goal == PlanGoal.exam && examDate != null) ||
      ((goal == PlanGoal.catchUp || goal == PlanGoal.revise) &&
          targetDate != null);

  /// The same input with other [lectures] (e.g. without the ones triage dropped).
  PlannerInput withLectures(List<PlannerLecture> lectures) => PlannerInput(
    startDate: startDate,
    goal: goal,
    examDate: examDate,
    targetDate: targetDate,
    hoursPerDay: hoursPerDay,
    lectures: lectures,
    dueCardCount: dueCardCount,
    minutesUsedToday: minutesUsedToday,
    pace: pace,
    sessionMinutes: sessionMinutes,
    breakMinutes: breakMinutes,
    taskOrder: taskOrder,
    mix: mix,
    breakDates: breakDates,
    dayMinutes: dayMinutes,
  );

  /// The same input with the pace applied to the learning still to do.
  PlannerInput _paced() {
    if (pace == 1.0) return this;
    return PlannerInput(
      startDate: startDate,
      goal: goal,
      examDate: examDate,
      targetDate: targetDate,
      hoursPerDay: hoursPerDay,
      lectures: [
        for (final l in lectures)
          PlannerLecture(
            id: l.id,
            orderIndex: l.orderIndex,
            estimatedMinutes:
                max(0, l.minutesDone) + (l.remainingMinutes * pace).ceil(),
            minutesDone: max(0, l.minutesDone),
            quizScore: l.quizScore,
            strength: l.strength,
            reviewWeight: l.reviewWeight,
          ),
      ],
      dueCardCount: dueCardCount,
      minutesUsedToday: minutesUsedToday,
      sessionMinutes: sessionMinutes,
      breakMinutes: breakMinutes,
      taskOrder: taskOrder,
      mix: mix,
      breakDates: breakDates,
      dayMinutes: dayMinutes,
    );
  }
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
    this.breakDateMinutes = const {},
    this.neededMinutes = 0,
  });

  /// All the work the plan wants to cover (learning, cards, quizzes, mock exams), in minutes,
  /// whether it fits or not. Used to share days between overlapping plans (§2.11).
  final int neededMinutes;

  /// Break dates in the plan's window that had study hours, with the minutes moved to other
  /// days (for the `break_date` reason code).
  final Map<CalendarDate, int> breakDateMinutes;

  /// False when the material does not fit the available time (or the exam date has passed).
  final bool fits;

  /// Average hours per study day needed to cover everything, rounded up to 0.5.
  final double requiredHoursPerDay;

  /// Sorted by date.
  final List<PlannedTask> tasks;
}

GeneratedPlan generatePlan(PlannerInput unpaced) {
  final input = unpaced._paced();
  final examDate = input.examDate;
  switch (input.goal) {
    case PlanGoal.exam when examDate != null:
      return _examPlan(input, examDate);
    case PlanGoal.exam:
    case PlanGoal.keepUp:
      return _keepUpPlan(input);
    case PlanGoal.catchUp:
      return _catchUpPlan(input);
    case PlanGoal.revise:
      return _revisePlan(input);
  }
}

GeneratedPlan _examPlan(PlannerInput input, CalendarDate examDate) {
  final days = input.startDate.daysUntil(
    examDate,
  ); // exam day itself is not planned
  final lectures = _learnOrder(input);
  final cardMinutes = _cardMinutes(input);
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
      neededMinutes: totalNeed,
      tasks: const [],
    );
  }

  final window = _Window(input, days);
  final reviewShare = input.mix == StudyMix.moreQuizzes ? 0.4 : 0.3;
  final finalDays = days >= 2 ? max(1, (days * 0.1).round()) : 0;
  final reviewDays = days >= 3 ? (days * reviewShare).round() : 0;
  final learnDays = days - finalDays - reviewDays;

  PlanPhase phaseOf(int day) => day < learnDays
      ? PlanPhase.learn
      : day < learnDays + reviewDays
      ? PlanPhase.review
      : PlanPhase.finalPhase;

  // 1. Cards due today.
  window.addDueCards(input, phaseOf(0));

  // 2. Learn, spilling into later days when needed.
  final (allLearned, _) = window.learn(lectures);

  // 3. Review: weakest lectures first, at most once per lecture per day.
  final byWeakness = _weakestFirst(lectures);
  final quizzed = <String>{};
  final rounds = _ReviewRounds(byWeakness);
  for (var d = learnDays; d < learnDays + reviewDays; d++) {
    if (input.mix == StudyMix.moreCards) {
      window.addCardBlock(d, PlanPhase.review);
    }
    rounds.fillDay(
      () => window.avail(d) >= quizMinutes,
      quizzed,
      (lecture) => window.add(
        d,
        PlanPhase.review,
        PlanTaskType.quiz,
        quizMinutes,
        lectureId: lecture.id,
      ),
    );
  }

  // 4. Final: a mock exam on each final day.
  var hasMock = false;
  if (lectures.isNotEmpty) {
    for (var d = days - finalDays; d < days; d++) {
      if (window.avail(d) >= minMockExamMinutes) {
        window.add(
          d,
          PlanPhase.finalPhase,
          PlanTaskType.mockExam,
          min(window.avail(d), mockExamMinutes),
        );
        hasMock = true;
      }
    }
  }

  // Few days: place what did not fit its phase on the latest day that still has time.
  int? latestWith(int minutes) {
    for (var d = days - 1; d >= 0; d--) {
      if (window.avail(d) >= minutes) return d;
    }
    return null;
  }

  for (final lecture in byWeakness.where((l) => !quizzed.contains(l.id))) {
    final d = latestWith(quizMinutes);
    if (d == null) break;
    window.add(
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
      window.add(
        d,
        PlanPhase.finalPhase,
        PlanTaskType.mockExam,
        min(window.avail(d), mockExamMinutes),
      );
      hasMock = true;
    }
  }

  final fits =
      allLearned &&
      quizzed.length == lectures.length &&
      (lectures.isEmpty || hasMock);
  return GeneratedPlan(
    fits: fits,
    requiredHoursPerDay: _roundUpToHalf(totalNeed / days / 60),
    neededMinutes: totalNeed,
    tasks: window.sorted(),
    breakDateMinutes: window.breakDateMinutes,
  );
}

double _roundUpToHalf(double hours) => (hours * 2).ceil() / 2;

/// Days and free minutes of a plan window, and the tasks placed in it.
class _Window {
  _Window(PlannerInput input, int days)
    : dates = [for (var i = 0; i < days; i++) input.startDate.addDays(i)],
      free = [
        for (var i = 0; i < days; i++)
          input.dayMinutes[input.startDate.addDays(i)]?.clamp(0, 16 * 60) ??
              (input.hoursPerDay
                          .forWeekday(input.startDate.addDays(i).weekday)
                          .clamp(0, 16) *
                      60)
                  .floor(),
      ],
      sessionMinutes = input.sessionMinutes,
      breakMinutes = max(0, input.breakMinutes),
      blocks = List.filled(max(0, days), 0) {
    _moveBreakDates(input.breakDates);
    if (days > 0) {
      free[0] = max(0, free[0] - max(0, input.minutesUsedToday));
      // Studied today already: the next block comes after a break.
      if (input.minutesUsedToday > 0) blocks[0] = 1;
    }
  }

  final List<CalendarDate> dates;
  final List<int> free;
  final tasks = <PlannedTask>[];

  /// Break dates of the window that had hours, and the minutes they moved.
  final breakDateMinutes = <CalendarDate, int>{};

  /// Days of the window that are break dates.
  final _breakDays = <int>{};

  /// Empties the break dates and gives their minutes to the other days with hours, the same
  /// share of each day's own hours, at most [maxBreakExtra] (§2.15).
  void _moveBreakDates(Set<CalendarDate> breakDates) {
    if (breakDates.isEmpty) return;
    var moved = 0;
    for (var i = 0; i < dates.length; i++) {
      if (!breakDates.contains(dates[i])) continue;
      _breakDays.add(i);
      if (free[i] > 0) breakDateMinutes[dates[i]] = free[i];
      moved += free[i];
      free[i] = 0;
    }
    final others = free.fold<int>(0, (s, m) => s + m);
    if (moved == 0 || others == 0) return;
    final extra = min(maxBreakExtra, moved / others);
    for (var i = 0; i < free.length; i++) {
      free[i] = min(16 * 60, (free[i] * (1 + extra)).floor());
    }
  }

  /// Longest single task.
  final int? sessionMinutes;

  /// Break before every block of a day but the first.
  final int breakMinutes;

  /// Blocks placed on each day so far.
  final List<int> blocks;

  int get length => dates.length;

  /// Minutes the next block on [day] can take, after its break.
  int avail(int day) =>
      max(0, free[day] - (blocks[day] > 0 ? breakMinutes : 0));

  /// Adds a task, taking its break (if it isn't the day's first block) and minutes from the
  /// day. [withBreak] false for time already set aside.
  void add(
    int day,
    PlanPhase phase,
    PlanTaskType type,
    int minutes, {
    String? lectureId,
    int? cardCount,
    bool withBreak = true,
  }) {
    final pause = withBreak && blocks[day] > 0 ? breakMinutes : 0;
    blocks[day]++;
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
    free[day] = max(0, free[day] - pause - minutes);
  }

  /// A flashcard block on [day] (`mix = more_cards`), not on today: today's due cards have
  /// their own task.
  void addCardBlock(int day, PlanPhase phase) {
    if (day == 0) return;
    final minutes = min(
      avail(day),
      min(cardBlockMinutes, sessionMinutes ?? cardBlockMinutes),
    );
    if (minutes >= minCardBlockMinutes) {
      add(day, phase, PlanTaskType.reviewCards, minutes);
    }
  }

  /// Today's due cards, first thing. Returns their minutes.
  int addDueCards(PlannerInput input, PlanPhase phase) {
    final minutes = _cardMinutes(input);
    // Today is a break date: the cards wait (they are due again tomorrow).
    if (minutes > 0 && length > 0 && !_breakDays.contains(0)) {
      add(
        0,
        phase,
        PlanTaskType.reviewCards,
        minutes,
        cardCount: input.dueCardCount,
      );
    }
    return minutes;
  }

  /// Learning in lecture order from the first day, splitting lectures over days. Returns
  /// whether everything was learned and the index of the last day used.
  (bool, int) learn(List<PlannerLecture> lectures) {
    var day = 0;
    var lastUsed = 0;
    for (final lecture in lectures) {
      var left = lecture.remainingMinutes;
      while (left > 0) {
        // After a break, a block needs at least minBlockMinutes (or what is left).
        while (day < length &&
            (avail(day) == 0 ||
                (blocks[day] > 0 &&
                    breakMinutes > 0 &&
                    avail(day) < min(left, minBlockMinutes)))) {
          day++;
        }
        if (day >= length) return (false, lastUsed);
        final minutes = sessionMinutes == null
            ? min(left, avail(day))
            : min(min(left, avail(day)), sessionMinutes!);
        add(
          day,
          PlanPhase.learn,
          PlanTaskType.learnLecture,
          minutes,
          lectureId: lecture.id,
        );
        lastUsed = day;
        left -= minutes;
      }
    }
    return (true, lastUsed);
  }

  /// With `mix = more_cards`, a flashcard block on every day after today through [lastDay]
  /// (default: the whole window) that has time left.
  void addCardBlocksAfterLearning(PlannerInput input, {int? lastDay}) {
    if (input.mix != StudyMix.moreCards) return;
    for (var d = 1; d <= min(lastDay ?? length - 1, length - 1); d++) {
      addCardBlock(d, PlanPhase.learn);
    }
  }

  /// Sorted by date; within a day in the order added.
  List<PlannedTask> sorted() {
    final order = {for (final (i, d) in dates.indexed) d: i};
    final indexes = List.generate(tasks.length, (i) => i)
      ..sort((a, b) {
        final byDay = order[tasks[a].date]!.compareTo(order[tasks[b].date]!);
        return byDay != 0 ? byDay : a.compareTo(b);
      });
    return List.unmodifiable([for (final i in indexes) tasks[i]]);
  }
}

int _cardMinutes(PlannerInput input) =>
    (max(0, input.dueCardCount) * secondsPerCard / 60).ceil();

List<PlannerLecture> _inOrder(List<PlannerLecture> lectures) =>
    [...lectures]..sort((a, b) {
      final byOrder = a.orderIndex.compareTo(b.orderIndex);
      return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
    });

/// The order lectures are learned in ([PlannerInput.taskOrder]). `hardest_first`: weak
/// lectures, then normal, then strong; within each, the lowest quiz score first (untested
/// ones after the tested), then lecture order.
List<PlannerLecture> _learnOrder(PlannerInput input) {
  final inOrder = _inOrder(input.lectures);
  if (input.taskOrder != TaskOrder.hardestFirst) return inOrder;
  final position = {for (final (i, l) in inOrder.indexed) l.id: i};
  int rank(LectureStrength s) => switch (s) {
    LectureStrength.weak => 0,
    LectureStrength.normal => 1,
    LectureStrength.strong => 2,
  };
  return inOrder..sort((a, b) {
    var c = rank(a.strength).compareTo(rank(b.strength));
    if (c != 0) return c;
    c = (a.quizScore ?? 2).compareTo(b.quizScore ?? 2);
    if (c != 0) return c;
    return position[a.id]!.compareTo(position[b.id]!);
  });
}

List<PlannerLecture> _weakestFirst(List<PlannerLecture> lectures) =>
    [...lectures]..sort((a, b) {
      final byScore = (a.quizScore ?? -1).compareTo(b.quizScore ?? -1);
      if (byScore != 0) return byScore;
      final byOrder = a.orderIndex.compareTo(b.orderIndex);
      return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
    });

/// Days from the start through [target] inclusive; 0 when the target has passed.
int _daysThrough(CalendarDate start, CalendarDate target) =>
    max(0, start.daysUntil(target) + 1);

GeneratedPlan _keepUpPlan(PlannerInput input) {
  final window = _Window(input, keepUpDays);
  final cards = window.addDueCards(input, PlanPhase.learn);
  final lectures = _learnOrder(input);
  final (learned, _) = window.learn(lectures);
  window.addCardBlocksAfterLearning(input);
  final need = cards + lectures.fold<int>(0, (s, l) => s + l.remainingMinutes);
  return GeneratedPlan(
    fits: learned,
    requiredHoursPerDay: _roundUpToHalf(need / keepUpDays / 60),
    neededMinutes: need,
    tasks: window.sorted(),
    breakDateMinutes: window.breakDateMinutes,
  );
}

GeneratedPlan _catchUpPlan(PlannerInput input) {
  final target = input.targetDate;
  final days = target == null
      ? openCatchUpDays
      : _daysThrough(input.startDate, target);
  final lectures = _learnOrder(input);
  final need =
      _cardMinutes(input) +
      lectures.fold<int>(0, (s, l) => s + l.remainingMinutes);
  if (days == 0) {
    return GeneratedPlan(
      fits: false,
      requiredHoursPerDay: _roundUpToHalf(need / 60),
      neededMinutes: need,
      tasks: const [],
    );
  }
  final window = _Window(input, days);
  window.addDueCards(input, PlanPhase.learn);
  final (learned, lastUsed) = window.learn(lectures);
  // Without a target the plan ends with the learning: no flashcard blocks after it.
  window.addCardBlocksAfterLearning(
    input,
    lastDay: target == null ? lastUsed : null,
  );
  // Without a target, the pace is the one the student chose: averaged over the days used.
  final spread = target == null ? lastUsed + 1 : days;
  return GeneratedPlan(
    fits: learned,
    requiredHoursPerDay: _roundUpToHalf(need / spread / 60),
    neededMinutes: need,
    tasks: window.sorted(),
    breakDateMinutes: window.breakDateMinutes,
  );
}

GeneratedPlan _revisePlan(PlannerInput input) {
  final target = input.targetDate;
  final days = target == null
      ? openReviseDays
      : _daysThrough(input.startDate, target);
  final lectures = _weakestFirst(input.lectures);
  final wantsMock = target != null && lectures.isNotEmpty;
  final need =
      _cardMinutes(input) +
      lectures.length * quizMinutes +
      (wantsMock ? mockExamMinutes : 0);
  if (days == 0) {
    return GeneratedPlan(
      fits: false,
      requiredHoursPerDay: _roundUpToHalf(need / 60),
      neededMinutes: need,
      tasks: const [],
    );
  }
  final window = _Window(input, days);
  window.addDueCards(input, PlanPhase.review);

  // The mock exam takes the last day's time first, so quizzes fill around it.
  var hasMock = false;
  var mockMinutes = 0;
  final last = days - 1;
  if (wantsMock && window.free[last] >= minMockExamMinutes) {
    // Set aside as the day's first block, so quizzes around it take their breaks.
    mockMinutes = min(window.free[last], mockExamMinutes);
    window.free[last] -= mockMinutes;
    window.blocks[last]++;
    hasMock = true;
  }

  final quizzed = <String>{};
  final rounds = _ReviewRounds(lectures);
  for (var d = 0; d < days && lectures.isNotEmpty; d++) {
    if (input.mix == StudyMix.moreCards) {
      window.addCardBlock(d, PlanPhase.review);
    }
    rounds.fillDay(
      () => window.avail(d) >= quizMinutes,
      quizzed,
      (lecture) => window.add(
        d,
        PlanPhase.review,
        PlanTaskType.quiz,
        quizMinutes,
        lectureId: lecture.id,
      ),
    );
  }
  if (hasMock) {
    window.free[last] += mockMinutes;
    window.blocks[last]--;
    window.add(
      last,
      PlanPhase.finalPhase,
      PlanTaskType.mockExam,
      mockMinutes,
      withBreak: false,
    );
  }

  return GeneratedPlan(
    fits: quizzed.length == lectures.length && (!wantsMock || hasMock),
    requiredHoursPerDay: _roundUpToHalf(need / days / 60),
    neededMinutes: need,
    tasks: window.sorted(),
    breakDateMinutes: window.breakDateMinutes,
  );
}

/// Review quizzes in rounds over the lectures, weakest first (contracts §2.15): a weak lecture
/// comes up twice per round, a strong one only until it has been quizzed once, and no lecture
/// more than once a day.
class _ReviewRounds {
  _ReviewRounds(List<PlannerLecture> weakestFirst)
    : _cycle = [...weakestFirst, ...weakestFirst.where((l) => l._extraReview)];

  final List<PlannerLecture> _cycle;
  var _next = 0;

  /// Adds quizzes to one day while [hasTime], recording each lecture in [quizzed].
  void fillDay(
    bool Function() hasTime,
    Set<String> quizzed,
    void Function(PlannerLecture) add,
  ) {
    final today = <String>{};
    for (var n = 0; n < _cycle.length && hasTime(); n++) {
      final lecture = _cycle[_next % _cycle.length];
      _next++;
      if (today.contains(lecture.id)) continue;
      if (lecture._onceOnly && quizzed.contains(lecture.id)) {
        continue;
      }
      add(lecture);
      today.add(lecture.id);
      quizzed.add(lecture.id);
    }
  }
}
