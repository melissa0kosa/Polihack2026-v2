import 'dart:math';

import 'planner.dart';

/// What the planner learns from the student's activity (contracts §2.15 "What the planner
/// learns from activity", issue #174). Pure functions over local data; no AI.

/// Pace is used only with at least this many measured learn tasks.
const minPaceTasks = 3;

/// Measured learn tasks that count for the pace (the most recent ones).
const paceTaskWindow = 20;
const minPace = 0.5;
const maxPace = 2.0;

/// A pace this close to 1.0 changes nothing worth telling.
const paceTolerance = 0.05;

/// Days looked back for skipped weekdays.
const skippedWeekdayLookback = 28;

/// A weekday needs at least this many planned days to be judged.
const minPlannedDaysPerWeekday = 3;

/// Below this share of planned days with something done, a weekday counts as skipped.
const skippedWeekdayDoneRate = 0.3;

/// Days looked back for the hours actually studied.
const hoursMismatchLookback = 28;

/// The hours are judged only after this many days of measured study.
const minHoursMismatchDays = 7;

/// Measured time this far (as a share) from the hours set counts as a mismatch.
const hoursMismatchTolerance = 0.3;

/// AI weights are clamped to this range (contracts §2.11 `ai_weight`).
const minAiWeight = 0.5;
const maxAiWeight = 2.0;

/// Weak / strong lectures.
const weakQuizScore = 0.6;
const strongQuizScore = 0.85;
const weakAverageLapses = 2.0;

/// How the student is doing on a lecture, from quizzes and flashcards.
enum LectureStrength { weak, normal, strong }

/// One reason why this version of the plan differs from the plain one (contracts §2.11
/// `adjustments`). [fields] holds the code's fields with their contract names.
class PlanAdjustment {
  const PlanAdjustment(this.code, [this.fields = const {}]);

  factory PlanAdjustment.fromJson(Map<String, Object?> json) =>
      PlanAdjustment('${json['code']}', {
        for (final e in json.entries)
          if (e.key != 'code') e.key: e.value,
      });

  static PlanAdjustment pace(double factor) =>
      PlanAdjustment('pace', {'factor': _round2(factor)});
  static PlanAdjustment skippedWeekday(int weekday) =>
      PlanAdjustment('skipped_weekday', {'weekday': weekdayKey(weekday)});
  static PlanAdjustment restDay(int weekday) =>
      PlanAdjustment('rest_day', {'weekday': weekdayKey(weekday)});

  /// A break date (`YYYY-MM-DD`) whose [minutes] moved to other days (v10).
  static PlanAdjustment breakDate(String date, int minutes) =>
      PlanAdjustment('break_date', {'date': date, 'minutes': minutes});

  /// Another course's plan takes [minutes] of [date]'s budget (v10, "Plans that overlap").
  static PlanAdjustment examClash(String courseId, String date, int minutes) =>
      PlanAdjustment('exam_clash', {
        'course_id': courseId,
        'date': date,
        'minutes': minutes,
      });

  /// Triage left [lectureId] out because the work doesn't fit (v10). [reason] is
  /// [droppedLowYield] or [droppedStrong].
  static PlanAdjustment dropped(String lectureId, String reason) =>
      PlanAdjustment('dropped', {'lecture_id': lectureId, 'reason': reason});
  static PlanAdjustment behind(int minutes, {String? lectureId}) =>
      PlanAdjustment('behind', {'minutes': minutes, 'lecture_id': ?lectureId});
  static PlanAdjustment hoursMismatch({
    required int plannedMinutes,
    required int actualMinutes,
  }) => PlanAdjustment('hours_mismatch', {
    'planned_minutes': plannedMinutes,
    'actual_minutes': actualMinutes,
  });
  static PlanAdjustment aiWeight(String lectureId, double factor) =>
      PlanAdjustment('ai_weight', {
        'lecture_id': lectureId,
        'factor': _round2(factor),
      });

  /// A course weight from `POST /v1/plan/advice` (v10): multiplies that course's required
  /// rate when overlapping plans share a day.
  static PlanAdjustment aiCourseWeight(String courseId, double factor) =>
      PlanAdjustment('ai_course_weight', {
        'course_id': courseId,
        'factor': _round2(factor),
      });
  static PlanAdjustment weakLecture(String lectureId) =>
      PlanAdjustment('weak_lecture', {'lecture_id': lectureId});
  static PlanAdjustment strongLecture(String lectureId) =>
      PlanAdjustment('strong_lecture', {'lecture_id': lectureId});

  /// `pace`, `skipped_weekday`, `hours_mismatch`, `behind`, `weak_lecture`, `strong_lecture`,
  /// `rest_day`, `ai_weight` (v7), `break_date`, `exam_clash`, `dropped`, `ai_course_weight` (v10) and later ones. Screens ignore codes they don't know.
  final String code;
  final Map<String, Object?> fields;

  Map<String, Object?> toJson() => {'code': code, ...fields};

  @override
  bool operator ==(Object other) =>
      other is PlanAdjustment &&
      other.code == code &&
      other.fields.length == fields.length &&
      fields.entries.every((e) => other.fields[e.key] == e.value);

  @override
  int get hashCode => Object.hash(
    code,
    Object.hashAllUnordered(
      fields.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );

  @override
  String toString() => 'PlanAdjustment(${toJson()})';
}

const _weekdayKeys = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

/// `mon` … `sun` for [DateTime.monday] … [DateTime.sunday].
String weekdayKey(int weekday) => _weekdayKeys[weekday - 1];

double _round2(double x) => (x * 100).round() / 100;

/// The pace factor from measured learn tasks, most recent first, as (estimated, actual)
/// minutes: total actual ÷ total estimated over the last [paceTaskWindow], clamped to
/// [minPace]–[maxPace]. Null with fewer than [minPaceTasks] usable tasks.
double? paceFactor(List<(int estimated, int actual)> recentLearnTasks) {
  final usable = recentLearnTasks
      .where((t) => t.$1 > 0 && t.$2 >= 0)
      .take(paceTaskWindow)
      .toList();
  if (usable.length < minPaceTasks) return null;
  final estimated = usable.fold<int>(0, (s, t) => s + t.$1);
  final actual = usable.fold<int>(0, (s, t) => s + t.$2);
  return _round2((actual / estimated).clamp(minPace, maxPace));
}

/// Weekdays the student usually skips. [plannedDays] are the past days (within
/// [skippedWeekdayLookback]) on which study was planned; [doneDays] the days on which at least
/// one task was ticked off. A weekday with at least [minPlannedDaysPerWeekday] planned days and
/// fewer than [skippedWeekdayDoneRate] of them done is skipped.
///
/// When every judged weekday would count as skipped, none is: the student is away or not
/// ticking tasks off, and moving work to "better" days would only move it to other skipped
/// days.
Set<int> skippedWeekdays({
  required Iterable<CalendarDate> plannedDays,
  required Set<CalendarDate> doneDays,
}) {
  final planned = <int, int>{};
  final done = <int, int>{};
  for (final day in plannedDays.toSet()) {
    planned[day.weekday] = (planned[day.weekday] ?? 0) + 1;
    if (doneDays.contains(day)) {
      done[day.weekday] = (done[day.weekday] ?? 0) + 1;
    }
  }
  final judged = [
    for (final e in planned.entries)
      if (e.value >= minPlannedDaysPerWeekday) e.key,
  ];
  final skipped = {
    for (final w in judged)
      if ((done[w] ?? 0) / planned[w]! < skippedWeekdayDoneRate) w,
  };
  return skipped.length == judged.length ? const {} : skipped;
}

/// Weak: best of the last 3 quiz scores below [weakQuizScore], or the lecture's flashcards
/// forgotten on average [weakAverageLapses]+ times. Strong: best score [strongQuizScore]+ and
/// no lapses at all. [recentScores] are the latest finished quiz attempts, newest first.
LectureStrength lectureStrength({
  required List<double> recentScores,
  double? averageLapses,
}) {
  final best = recentScores.isEmpty ? null : recentScores.take(3).reduce(max);
  final lapses = averageLapses ?? 0;
  if ((best != null && best < weakQuizScore) || lapses >= weakAverageLapses) {
    return LectureStrength.weak;
  }
  if (best != null && best >= strongQuizScore && lapses == 0) {
    return LectureStrength.strong;
  }
  return LectureStrength.normal;
}

/// [hours] with nothing on [restDays] and half the hours (rounded down to 0.5) on
/// [skippedWeekdays].
WeeklyHours effectiveHours(
  WeeklyHours hours, {
  Set<int> restDays = const {},
  Set<int> skippedWeekdays = const {},
}) {
  double h(int weekday) {
    if (restDays.contains(weekday)) return 0;
    final base = hours.forWeekday(weekday);
    if (!skippedWeekdays.contains(weekday)) return base;
    return (base / 2 * 2).floor() / 2; // half, in steps of 0.5
  }

  return WeeklyHours(
    mon: h(DateTime.monday),
    tue: h(DateTime.tuesday),
    wed: h(DateTime.wednesday),
    thu: h(DateTime.thursday),
    fri: h(DateTime.friday),
    sat: h(DateTime.saturday),
    sun: h(DateTime.sunday),
  );
}

/// Contract enum `StudyPreferences.task_order` (§2.15, v7).
enum TaskOrder {
  courseOrder('course_order'),
  hardestFirst('hardest_first');

  const TaskOrder(this.value);
  final String value;

  /// Unknown or missing values fall back to the default (§2.15).
  static TaskOrder parse(String? value) =>
      values.firstWhere((v) => v.value == value, orElse: () => courseOrder);
}

/// Contract enum `StudyPreferences.mix` (§2.15, v7).
enum StudyMix {
  balanced('balanced'),
  moreCards('more_cards'),
  moreQuizzes('more_quizzes');

  const StudyMix(this.value);
  final String value;

  /// Unknown or missing values fall back to the default (§2.15).
  static StudyMix parse(String? value) =>
      values.firstWhere((v) => v.value == value, orElse: () => balanced);
}

/// `hours_mismatch` (contracts §2.11): the plan's weekly hours against the time actually
/// measured on its tasks (`actual_minutes`), both per week. [measured] is the date and
/// minutes of every task with `actual_minutes` from the last [hoursMismatchLookback] days
/// (before today). [since] is the plan's first task date: a younger plan is judged over the
/// days it has existed, and not before [minHoursMismatchDays] days.
///
/// Null when there is too little to judge (fewer than [minPaceTasks] measured tasks, or no
/// hours set) or when the time studied is within [hoursMismatchTolerance] of the hours set.
PlanAdjustment? hoursMismatch({
  required WeeklyHours hours,
  required List<(CalendarDate date, int minutes)> measured,
  required CalendarDate since,
  required CalendarDate today,
}) {
  final plannedPerWeek = [
    for (var w = DateTime.monday; w <= DateTime.sunday; w++)
      hours.forWeekday(w),
  ].fold<double>(0, (a, h) => a + h * 60).round();
  if (plannedPerWeek <= 0) return null;
  final days = min(hoursMismatchLookback, max(0, since.daysUntil(today)));
  if (days < minHoursMismatchDays) return null;
  final start = today.addDays(-days);
  final inWindow = [
    for (final (date, minutes) in measured)
      if (date.compareTo(start) >= 0 && date.compareTo(today) < 0) minutes,
  ];
  if (inWindow.length < minPaceTasks) return null;
  final actualPerWeek = (inWindow.fold(0, (a, m) => a + max(0, m)) * 7 / days)
      .round();
  final off = (actualPerWeek - plannedPerWeek).abs() / plannedPerWeek;
  if (off <= hoursMismatchTolerance) return null;
  return PlanAdjustment.hoursMismatch(
    plannedMinutes: plannedPerWeek,
    actualMinutes: actualPerWeek,
  );
}
