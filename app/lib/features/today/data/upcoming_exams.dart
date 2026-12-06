import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/database.dart';
import '../../../core/planner/planner.dart';
import '../../study_plan/data/study_plan_providers.dart';

/// One course's exam, for the countdown on Today.
class UpcomingExam {
  const UpcomingExam({
    required this.courseId,
    required this.courseName,
    required this.date,
    required this.daysLeft,
  });

  final String courseId;
  final String courseName;
  final CalendarDate date;

  /// 0 on the exam day, 1 the day before.
  final int daysLeft;
}

/// Exams from today on, soonest first: the exam dates of live study plans
/// whose course is live too. One per course (its soonest).
Future<List<UpcomingExam>> readUpcomingExams(
  AppDatabase db,
  CalendarDate today,
) async {
  final p = db.studyPlans;
  final c = db.courses;
  final rows =
      await (db.select(p).join([innerJoin(c, c.id.equalsExp(p.courseId))])
            ..where(
              p.deletedAt.isNull() &
                  c.deletedAt.isNull() &
                  p.examDate.isNotNull() &
                  // `YYYY-MM-DD` text sorts like the date.
                  p.examDate.isBiggerOrEqualValue('$today'),
            ))
          .get();
  final byCourse = <String, UpcomingExam>{};
  final from = DateTime.utc(today.year, today.month, today.day);
  for (final row in rows) {
    final plan = row.readTable(p);
    final course = row.readTable(c);
    final CalendarDate date;
    try {
      date = CalendarDate.parse(plan.examDate!);
    } on FormatException {
      continue; // A malformed synced date: skip it, don't break Today.
    }
    final exam = UpcomingExam(
      courseId: course.id,
      courseName: course.name,
      date: date,
      daysLeft: DateTime.utc(
        date.year,
        date.month,
        date.day,
      ).difference(from).inDays,
    );
    final known = byCourse[course.id];
    if (known == null || exam.daysLeft < known.daysLeft) {
      byCourse[course.id] = exam;
    }
  }
  return byCourse.values.toList()..sort((a, b) {
    final d = a.daysLeft.compareTo(b.daysLeft);
    return d != 0 ? d : a.courseName.compareTo(b.courseName);
  });
}

/// [readUpcomingExams], read again whenever plans or courses change.
final upcomingExamsProvider = StreamProvider<List<UpcomingExam>>((ref) async* {
  final db = ref.watch(appDatabaseProvider);
  CalendarDate today() => CalendarDate.of(ref.read(planClockProvider)());
  yield await readUpcomingExams(db, today());
  await for (final _ in db.tableUpdates(
    TableUpdateQuery.onAllTables([db.studyPlans, db.courses]),
  )) {
    yield await readUpcomingExams(db, today());
  }
});
