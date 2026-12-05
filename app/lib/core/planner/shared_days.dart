import 'dart:math';

import 'activity.dart' show PlanAdjustment;
import 'planner.dart';

/// One plan taking part in the split of shared days (contracts §2.11 "Plans that overlap",
/// v10, issue #179 / #264).
class SharedPlan {
  const SharedPlan({
    required this.planId,
    required this.courseId,
    required this.courseName,
    required this.windowEnd,
    required this.hours,
    required this.neededMinutes,
    this.examDate,
    this.hasEndDate = true,
    this.weight = 1.0,
  });

  final String planId;
  final String courseId;

  /// For ties (case-insensitive).
  final String courseName;

  /// The last date the plan is active: the day before the exam, the target date, or the end of
  /// the planner's window for plans without an end date.
  final CalendarDate windowEnd;

  /// The plan's own hours (rest days already 0).
  final WeeklyHours hours;

  /// All the work the plan wants to cover ([GeneratedPlan.neededMinutes]).
  final int neededMinutes;

  /// Set for exam plans: the day before it is the "last study day" (rule 1).
  final CalendarDate? examDate;

  /// False for `keep_up` and open-ended plans: their rate is the work of the next 7 days ÷ 7.
  final bool hasEndDate;

  /// An `ai_course_weight` multiplying the plan's rate (rule 3).
  final double weight;
}

/// The result of [shareDays].
class SharedDays {
  const SharedDays(this.minutes, this.clashes);

  /// Plan id -> its minutes on the dates it shares, for [PlannerInput.dayMinutes].
  final Map<String, Map<CalendarDate, int>> minutes;

  /// Plan id -> `exam_clash` reason codes: which other course took how much of which date.
  final Map<String, List<PlanAdjustment>> clashes;
}

/// Share at least this part of the last study day before an exam with that exam (rule 1).
const eveShare = 0.7;

/// Shortest block a plan gets on a shared day while it still has work (rule 2).
const minSharedBlockMinutes = 30;

/// Splits every date on which two or more plans still have work (contracts §2.11, v10):
///
/// 1. *Last study day before an exam:* at least [eveShare] of the day goes to that exam (split
///    by required rate if two exams are on the same next day).
/// 2. *Interleave:* every plan that still has work gets one block (`session_minutes`, at least
///    [minSharedBlockMinutes]), as far as the day allows.
/// 3. *Urgency:* the rest in proportion to each plan's required rate: remaining minutes ÷
///    remaining study days; `weight` multiplies it.
/// 4. *Ties:* earlier end date, then course name (case-insensitive), then course id.
///
/// The day's budget is the largest of the active plans' hours; a plan without hours of its own
/// that weekday takes no part. Break dates are left to the
/// planner (nothing is planned on them). A date with at most one plan that still has work is
/// not shared: that plan keeps its own hours. Remaining work goes down by each day's share, so
/// a plan whose work is done stops taking time from the others.
SharedDays shareDays({
  required CalendarDate today,
  required List<SharedPlan> plans,
  Set<CalendarDate> breakDates = const {},
  int? sessionMinutes,
}) {
  final minutes = <String, Map<CalendarDate, int>>{};
  final clashes = <String, List<PlanAdjustment>>{};
  if (plans.length < 2) return SharedDays(minutes, clashes);

  int own(SharedPlan p, CalendarDate d) =>
      (p.hours.forWeekday(d.weekday).clamp(0, 16) * 60).floor();
  bool studyDay(SharedPlan p, CalendarDate d) =>
      own(p, d) > 0 && !breakDates.contains(d);

  final order = [...plans]
    ..sort((a, b) {
      final byEnd = a.hasEndDate == b.hasEndDate
          ? a.windowEnd.compareTo(b.windowEnd)
          : (a.hasEndDate ? -1 : 1);
      if (byEnd != 0) return byEnd;
      final byName = a.courseName.toLowerCase().compareTo(
        b.courseName.toLowerCase(),
      );
      return byName != 0 ? byName : a.courseId.compareTo(b.courseId);
    });

  // The last study day before each exam.
  final eve = <String, CalendarDate>{};
  for (final p in plans) {
    if (p.examDate == null) continue;
    for (var d = p.windowEnd; d.compareTo(today) >= 0; d = d.addDays(-1)) {
      if (studyDay(p, d)) {
        eve[p.planId] = d;
        break;
      }
    }
  }

  final remaining = {for (final p in plans) p.planId: max(0, p.neededMinutes)};
  final lastDay = plans
      .map((p) => p.windowEnd)
      .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
  final block = max(minSharedBlockMinutes, sessionMinutes ?? 0);

  double rate(SharedPlan p, CalendarDate d) {
    final left = remaining[p.planId]!;
    if (!p.hasEndDate) return left / 7 * p.weight;
    var days = 0;
    for (var x = d; x.compareTo(p.windowEnd) <= 0; x = x.addDays(1)) {
      if (studyDay(p, x)) days++;
    }
    return left / max(1, days) * p.weight;
  }

  for (var d = today; d.compareTo(lastDay) <= 0; d = d.addDays(1)) {
    if (breakDates.contains(d)) continue;
    final active = [
      for (final p in order)
        if (d.compareTo(p.windowEnd) <= 0) p,
    ];
    final budget = active.fold<int>(0, (m, p) => max(m, own(p, d)));
    if (budget == 0) continue;
    // Only plans with hours of their own on this weekday take part: a course planned for
    // Saturdays only doesn't take time from the others on Monday.
    final working = [
      for (final p in active)
        if (remaining[p.planId]! > 0 && own(p, d) > 0) p,
    ];
    if (working.length < 2) {
      for (final p in working) {
        remaining[p.planId] = max(0, remaining[p.planId]! - own(p, d));
      }
      continue;
    }

    final alloc = {for (final p in working) p.planId: 0};
    var left = budget;
    int room(SharedPlan p) => remaining[p.planId]! - alloc[p.planId]!;

    // Shares [amount] by rate among [among], capped by their remaining work. Returns what no
    // one could take.
    int give(List<SharedPlan> among, int amount) {
      var pool = amount;
      var takers = [
        for (final p in among)
          if (room(p) > 0) p,
      ];
      while (pool > 0 && takers.isNotEmpty) {
        final rates = {for (final p in takers) p.planId: rate(p, d)};
        final total = rates.values.fold<double>(0, (a, b) => a + b);
        var handed = 0;
        for (final p in takers) {
          final share = total <= 0
              ? pool ~/ takers.length
              : (pool * rates[p.planId]! / total).floor();
          final take = min(share, room(p));
          alloc[p.planId] = alloc[p.planId]! + take;
          handed += take;
        }
        // Rounding: the leftover minutes go one by one in tie order.
        var rest = pool - handed;
        for (final p in takers) {
          if (rest == 0) break;
          final take = min(rest, room(p));
          alloc[p.planId] = alloc[p.planId]! + take;
          handed += take;
          rest -= take;
        }
        if (handed == 0) break;
        pool -= handed;
        takers = [
          for (final p in takers)
            if (room(p) > 0) p,
        ];
      }
      return pool;
    }

    // 1. The last study day before an exam.
    final eves = [
      for (final p in working)
        if (eve[p.planId] == d) p,
    ];
    if (eves.isNotEmpty) {
      final share = (budget * eveShare).ceil();
      left -= share - give(eves, share);
    }
    // 2. One block for every plan that still has work.
    for (final p in working) {
      if (left <= 0) break;
      if (alloc[p.planId]! > 0) continue;
      final take = min(min(block, left), room(p));
      alloc[p.planId] = alloc[p.planId]! + take;
      left -= take;
    }
    // 3. The rest by required rate.
    if (left > 0) left = give(working, left);

    for (final p in active) {
      final mine = alloc[p.planId] ?? 0;
      (minutes[p.planId] ??= {})[d] = mine;
      remaining[p.planId] = max(0, remaining[p.planId]! - mine);
      if (!alloc.containsKey(p.planId)) continue;
      for (final q in working) {
        final theirs = alloc[q.planId]!;
        if (q.planId == p.planId || theirs <= 0) continue;
        (clashes[p.planId] ??= []).add(
          PlanAdjustment.examClash(q.courseId, '$d', theirs),
        );
      }
    }
  }
  return SharedDays(minutes, clashes);
}
