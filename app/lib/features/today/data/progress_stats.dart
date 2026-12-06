import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/database.dart';
import '../../../core/planner/planner.dart';
import '../../study_plan/data/study_plan_providers.dart';

/// Today's analytics (progress ring and productivity chart).
class ProgressStats {
  const ProgressStats({
    required this.plannedToday,
    required this.doneToday,
    required this.days,
  });

  /// Minutes of plan tasks dated today, from every course's plan.
  final int plannedToday;

  /// Of those, the minutes of tasks marked done.
  final int doneToday;

  /// Minutes studied on each of the last 7 days, oldest first, today last.
  final List<({CalendarDate date, int minutes})> days;

  int get weekMinutes => days.fold(0, (s, d) => s + d.minutes);
}

/// Reads [ProgressStats] for [today].
///
/// Study time is the measured `actual_minutes` of plan tasks done that day,
/// or their estimate when nothing was measured, so it matches the plan.
Future<ProgressStats> readProgressStats(
  AppDatabase db,
  CalendarDate today,
) async {
  final t = db.studyTasks;
  final p = db.studyPlans;
  final live = t.deletedAt.isNull() & p.deletedAt.isNull();
  final join = [innerJoin(p, p.id.equalsExp(t.planId))];

  final todayRows =
      await (db.select(t).join(join)..where(live & t.date.equals('$today')))
          .get();
  var planned = 0;
  var done = 0;
  for (final row in todayRows) {
    final task = row.readTable(t);
    planned += task.estimatedMinutes;
    if (task.doneAt != null) done += task.estimatedMinutes;
  }

  final first = today.addDays(-6);
  final from = DateTime(first.year, first.month, first.day);
  final doneRows =
      await (db.select(t).join(join)
            ..where(live & t.doneAt.isBiggerOrEqualValue(from)))
          .get();
  final byDay = <CalendarDate, int>{};
  for (final row in doneRows) {
    final task = row.readTable(t);
    final day = CalendarDate.of(task.doneAt!.toLocal());
    byDay[day] =
        (byDay[day] ?? 0) + (task.actualMinutes ?? task.estimatedMinutes);
  }

  return ProgressStats(
    plannedToday: planned,
    doneToday: done,
    days: [
      for (var i = 0; i < 7; i++)
        (date: first.addDays(i), minutes: byDay[first.addDays(i)] ?? 0),
    ],
  );
}

/// [ProgressStats], read again whenever plans or tasks change.
final progressStatsProvider = StreamProvider<ProgressStats>((ref) async* {
  final db = ref.watch(appDatabaseProvider);
  CalendarDate today() => CalendarDate.of(ref.read(planClockProvider)());
  yield await readProgressStats(db, today());
  await for (final _ in db.tableUpdates(
    TableUpdateQuery.onAllTables([db.studyTasks, db.studyPlans]),
  )) {
    yield await readProgressStats(db, today());
  }
});
