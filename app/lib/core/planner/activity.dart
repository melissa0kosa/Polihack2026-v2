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
  static PlanAdjustment behind(int minutes, {String? lectureId}) =>
      PlanAdjustment('behind', {'minutes': minutes, 'lecture_id': ?lectureId});
  static PlanAdjustment weakLecture(String lectureId) =>
      PlanAdjustment('weak_lecture', {'lecture_id': lectureId});
  static PlanAdjustment strongLecture(String lectureId) =>
      PlanAdjustment('strong_lecture', {'lecture_id': lectureId});

  /// `pace`, `skipped_weekday`, `hours_mismatch`, `behind`, `weak_lecture`, `strong_lecture`,
  /// `rest_day`, `ai_weight` (v7) and later ones. Screens ignore codes they don't know.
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
