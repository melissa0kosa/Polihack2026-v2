import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/study_plan_repository.dart';
import '../../../core/planner/planner.dart';

/// The live plan of a course, or null when none was set up yet.
final studyPlanProvider = StreamProvider.family<StudyPlanView?, String>(
  (ref, courseId) =>
      ref.watch(studyPlanRepositoryProvider).watchPlan(courseId, anyGoal: true),
);

/// Local clock for "today"; tests override it.
final planClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Today in the user's local calendar.
CalendarDate planToday(WidgetRef ref) =>
    CalendarDate.of(ref.read(planClockProvider)());

/// The course shown on the Study plan tab; null shows all courses (#245).
class SelectedPlanCourse extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? courseId) => state = courseId;
}

final selectedPlanCourseProvider =
    NotifierProvider<SelectedPlanCourse, String?>(SelectedPlanCourse.new);
