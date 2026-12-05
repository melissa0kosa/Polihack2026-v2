import 'dart:async';

import '../../../core/models/quiz.dart';

/// Quiz questions and the user's attempts. Streams emit the current value
/// first and again after each change.
///
/// The local database (#13) implements this; the worker client (#22) fills
/// it from `GET /v1/lectures/{id}/quiz`.
abstract interface class QuizRepository {
  /// Questions of one lecture (not deleted).
  Stream<List<QuizQuestion>> watchLectureQuestions(String lectureId);

  /// Questions of every lecture in a course (not deleted).
  Stream<List<QuizQuestion>> watchCourseQuestions(String courseId);

  /// Attempts in a course, any order.
  Stream<List<QuizAttempt>> watchAttempts(String courseId);

  /// Saves a finished attempt (insert or replace by id).
  Future<void> saveAttempt(QuizAttempt attempt);
}

/// [QuizRepository] kept in memory, for tests and demo data.
class InMemoryQuizRepository implements QuizRepository {
  InMemoryQuizRepository({
    List<QuizQuestion> questions = const [],
    List<QuizAttempt> attempts = const [],
  }) : _questions = [...questions],
       _attempts = [...attempts];

  final List<QuizQuestion> _questions;
  final List<QuizAttempt> _attempts;
  final _changes = StreamController<void>.broadcast();

  List<QuizAttempt> get attempts => List.unmodifiable(_attempts);

  @override
  Stream<List<QuizQuestion>> watchLectureQuestions(String lectureId) =>
      _watch(() => _questions.where((q) => q.lectureId == lectureId).toList());

  @override
  Stream<List<QuizQuestion>> watchCourseQuestions(String courseId) =>
      _watch(() => _questions.where((q) => q.courseId == courseId).toList());

  @override
  Stream<List<QuizAttempt>> watchAttempts(String courseId) =>
      _watch(() => _attempts.where((a) => a.courseId == courseId).toList());

  @override
  Future<void> saveAttempt(QuizAttempt attempt) async {
    _attempts
      ..removeWhere((a) => a.id == attempt.id)
      ..add(attempt);
    if (!_changes.isClosed) _changes.add(null);
  }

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
