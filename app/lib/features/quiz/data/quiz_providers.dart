import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/db/database.dart';
import '../../../core/db/repositories/drift_quiz_repository.dart';
import '../../../core/models/quiz.dart';
import '../../demo/data/demo_pack_providers.dart';
import 'demo_quiz.dart';
import 'quiz_repository.dart';

/// Questions and attempts from the local database (#13), or demo questions
/// with `--dart-define=DEMO_DATA=true`.
final quizRepositoryProvider = Provider<QuizRepository>((ref) {
  if (usesDemoPack(ref) || !AppConfig.fromEnvironment().demoData) {
    return DriftQuizRepository(ref.watch(appDatabaseProvider));
  }
  final repository = demoQuizRepository();
  ref.onDispose(repository.dispose);
  return repository;
});

/// Randomness for question order and attempt ids; tests override it.
final quizRandomProvider = Provider<Random>((ref) => Random());

/// Clock for attempt timestamps; tests override it.
final quizClockProvider = Provider<DateTime Function()>(
  (ref) =>
      () => DateTime.now().toUtc(),
);

typedef QuizScope = ({String courseId, String? lectureId});

/// Questions of a lecture, or of the whole course when `lectureId` is null.
final quizQuestionsProvider =
    StreamProvider.family<List<QuizQuestion>, QuizScope>((ref, scope) {
      final repository = ref.watch(quizRepositoryProvider);
      final lectureId = scope.lectureId;
      return lectureId == null
          ? repository.watchCourseQuestions(scope.courseId)
          : repository.watchLectureQuestions(lectureId);
    });

/// Weak topics of a course over the saved attempts (contracts §2.10).
final weakTopicsProvider = StreamProvider.family<List<TopicResult>, String>((
  ref,
  courseId,
) async* {
  final repository = ref.watch(quizRepositoryProvider);
  final questions = await ref.watch(
    quizQuestionsProvider((courseId: courseId, lectureId: null)).future,
  );
  final topics = {for (final q in questions) q.id: q.topic};
  yield* repository
      .watchAttempts(courseId)
      .map((attempts) => weakTopics(attempts, topics));
});
