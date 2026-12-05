import 'dart:async';

import '../../../core/models/course.dart';
import '../../../core/models/lecture.dart';
import 'courses_repository.dart';

/// [CoursesRepository] kept in memory. Used for tests and as demo data until
/// the local database (#13) is connected.
class InMemoryCoursesRepository implements CoursesRepository {
  InMemoryCoursesRepository({
    List<Course> courses = const [],
    List<Lecture> lectures = const [],
    this.isDemo = false,
  }) : _courses = [...courses],
       _lectures = [...lectures];

  final List<Course> _courses;
  final List<Lecture> _lectures;
  final _changes = StreamController<void>.broadcast();

  @override
  final bool isDemo;

  List<Lecture> get lectures => List.unmodifiable(_lectures);

  @override
  Stream<List<Course>> watchCourses() => _watch(
    () => [..._courses]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
  );

  @override
  Stream<Course?> watchCourse(String courseId) =>
      _watch(() => _courses.where((c) => c.id == courseId).firstOrNull);

  @override
  Stream<List<Lecture>> watchLectures(String courseId) => _watch(
    () =>
        _lectures.where((l) => l.courseId == courseId).toList()
          ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex)),
  );

  void upsertCourse(Course course) {
    _courses
      ..removeWhere((c) => c.id == course.id)
      ..add(course);
    _notify();
  }

  void upsertLecture(Lecture lecture) {
    final i = _lectures.indexWhere((l) => l.id == lecture.id);
    if (i == -1) {
      _lectures.add(lecture);
    } else {
      _lectures[i] = lecture;
    }
    _notify();
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Emits `read()` on listen and after every change.
  Stream<T> _watch<T>(T Function() read) {
    StreamSubscription<void>? sub;
    late final StreamController<T> controller;
    controller = StreamController<T>(
      onListen: () {
        controller.add(read());
        sub = _changes.stream.listen((_) => controller.add(read()));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  Future<void> dispose() => _changes.close();
}
