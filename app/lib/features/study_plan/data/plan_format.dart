import 'package:material_ui/material_ui.dart';

import '../../../core/db/study_plan_repository.dart';
import '../../../core/planner/planner.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Short weekday name, 1 = Monday.
String weekdayName(int weekday) => _weekdays[weekday - 1];

/// "Mon 7 Dec", with the year when it is not [thisYear].
String formatDate(CalendarDate date, {int? thisYear}) {
  final base =
      '${weekdayName(date.weekday)} ${date.day} ${_months[date.month - 1]}';
  return thisYear == null || thisYear == date.year
      ? base
      : '$base ${date.year}';
}

/// "1.5 h", "2 h".
String formatHours(double hours) =>
    '${hours == hours.roundToDouble() ? hours.toInt() : hours} h';

/// "45 min", "1 h 30 min", "2 h".
String formatMinutes(int minutes) {
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h h' : '$h h $m min';
}

/// "2 h every day", or "Mon 2 h · Sat 4 h" (days off left out).
String describeHours(WeeklyHours hours) {
  final perDay = [for (var d = 1; d <= 7; d++) hours.forWeekday(d)];
  if (perDay.every((h) => h == perDay.first)) {
    return '${formatHours(perDay.first)} every day';
  }
  return [
    for (var d = 1; d <= 7; d++)
      if (perDay[d - 1] > 0) '${weekdayName(d)} ${formatHours(perDay[d - 1])}',
  ].join(' · ');
}

/// What a task asks the user to do. [lectureTitles] maps lecture ids to
/// titles; lectures not synced yet are "a lecture".
String taskTitle(StudyTaskView task, Map<String, String> lectureTitles) {
  final lecture = lectureTitles[task.lectureId] ?? 'a lecture';
  return switch (task.type) {
    'learn_lecture' => 'Learn $lecture',
    'review_cards' => switch (task.cardCount) {
      1 => 'Review 1 flashcard',
      final n? => 'Review $n flashcards',
      null => 'Review flashcards',
    },
    'quiz' => 'Quiz on $lecture',
    'mock_exam' => 'Mock exam (whole course)',
    _ => 'Study',
  };
}

IconData taskIcon(String type) => switch (type) {
  'learn_lecture' => Icons.menu_book_outlined,
  'review_cards' => Icons.style_outlined,
  'quiz' => Icons.quiz_outlined,
  'mock_exam' => Icons.assignment_outlined,
  _ => Icons.task_alt,
};

String phaseName(String phase) => switch (phase) {
  'learn' => 'Learn',
  'review' => 'Review',
  'final' => 'Final',
  _ => 'Study',
};

/// Where a task is done in the app, or null when it cannot be opened.
String? taskRoute(String courseId, StudyTaskView task) {
  final course = '/courses/${Uri.encodeComponent(courseId)}';
  final lectureId = task.lectureId;
  final lecture = lectureId == null
      ? null
      : '$course/lectures/${Uri.encodeComponent(lectureId)}';
  return switch (task.type) {
    'learn_lecture' => lecture,
    'quiz' => lecture == null ? null : '$lecture/quiz',
    'review_cards' => '$course/review',
    'mock_exam' => '$course/quiz',
    _ => null,
  };
}

/// The goal as the student picked it (#79).
String goalName(PlanGoal goal) => switch (goal) {
  PlanGoal.exam => 'Exam coming up',
  PlanGoal.catchUp => 'Catch up',
  PlanGoal.keepUp => 'Keep up',
  PlanGoal.revise => 'Revise',
};

/// Hours in a week of [hours].
double weeklyTotal(WeeklyHours hours) =>
    [for (var d = 1; d <= 7; d++) hours.forWeekday(d)].fold(0, (a, b) => a + b);

/// The plan header: 'Exam Mon 21 Dec · in 14 days', 'Catching up · by Fri
/// 18 Dec', 'Keeping up · 14 h a week', 'Revising'.
String planHeadline(StudyPlanView plan, CalendarDate today) {
  String by(CalendarDate? date) =>
      date == null ? '' : ' · by ${formatDate(date, thisYear: today.year)}';
  return switch (plan.goal) {
    PlanGoal.exam => switch (plan.examDateOrNull) {
      null => 'Exam',
      final exam =>
        'Exam ${formatDate(exam, thisYear: today.year)} · '
            '${switch (today.daysUntil(exam)) {
              <= 0 => 'passed',
              1 => 'tomorrow',
              final n => 'in $n days',
            }}',
    },
    PlanGoal.catchUp => 'Catching up${by(plan.targetDate)}',
    PlanGoal.keepUp =>
      'Keeping up · ${formatHours(weeklyTotal(plan.hoursPerDay))} a week',
    PlanGoal.revise => 'Revising${by(plan.targetDate)}',
  };
}

/// The date the plan works towards: the exam, or the target date.
CalendarDate? planDeadline(StudyPlanView plan) =>
    plan.goal == PlanGoal.exam ? plan.examDateOrNull : plan.targetDate;
