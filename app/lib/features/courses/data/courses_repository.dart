import '../../../core/models/course.dart';
import '../../../core/models/lecture.dart';

/// Read access to courses and lectures for the screens. Every method returns
/// a stream that emits the current value first and again after each change,
/// so lecture status updates show up live.
///
/// The local database (#13) implements this on drift.
abstract interface class CoursesRepository {
  /// Courses that are not deleted, sorted by name.
  Stream<List<Course>> watchCourses();

  /// One course, or null when it does not exist (or was deleted).
  Stream<Course?> watchCourse(String courseId);

  /// Lectures of a course, sorted by `order_index`.
  Stream<List<Lecture>> watchLectures(String courseId);

  /// True while the data is demo content rather than the user's own.
  bool get isDemo;
}
