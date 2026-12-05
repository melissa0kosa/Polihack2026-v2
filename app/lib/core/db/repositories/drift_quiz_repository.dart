import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../features/quiz/data/quiz_repository.dart';
import '../../models/quiz.dart';
import '../database.dart';
import 'drift_notes_repository.dart';

/// [QuizRepository] on the local database. Soft-deleted rows are hidden: after re-processing a
/// lecture the worker soft-deletes the old questions (contracts §3.3).
class DriftQuizRepository implements QuizRepository {
  DriftQuizRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? (() => DateTime.now().toUtc());

  final AppDatabase _db;
  final DateTime Function() _clock;

  @override
  Stream<List<QuizQuestion>> watchLectureQuestions(String lectureId) =>
      _watchQuestions((q) => q.lectureId.equals(lectureId));

  @override
  Stream<List<QuizQuestion>> watchCourseQuestions(String courseId) =>
      _watchQuestions((q) => q.courseId.equals(courseId));

  Stream<List<QuizQuestion>> _watchQuestions(
    Expression<bool> Function($QuizQuestionsTable q) filter,
  ) {
    final query = _db.select(_db.quizQuestions)
      ..where((q) => filter(q) & q.deletedAt.isNull())
      ..orderBy([
        (q) => OrderingTerm(expression: q.createdAt),
        (q) => OrderingTerm(expression: q.id),
      ]);
    return query.watch().map((rows) => rows.map(questionFromRow).toList());
  }

  @override
  Stream<List<QuizAttempt>> watchAttempts(String courseId) {
    final query = _db.select(_db.quizAttempts)
      ..where((a) => a.courseId.equals(courseId) & a.deletedAt.isNull())
      ..orderBy([(a) => OrderingTerm(expression: a.startedAt)]);
    return query.watch().map((rows) => rows.map(attemptFromRow).toList());
  }

  /// Inserts or replaces the attempt and marks it for sync.
  @override
  Future<void> saveAttempt(QuizAttempt attempt) async {
    final now = _clock();
    await _db
        .into(_db.quizAttempts)
        .insert(
          QuizAttemptsCompanion.insert(
            id: attempt.id,
            courseId: attempt.courseId,
            lectureId: Value(attempt.lectureId),
            startedAt: attempt.startedAt.toUtc(),
            finishedAt: Value(attempt.finishedAt?.toUtc()),
            answers: Value(
              jsonEncode([for (final a in attempt.answers) a.toJson()]),
            ),
            score: Value(attempt.score),
            updatedAt: Value(now),
            dirty: const Value(true),
          ),
          onConflict: DoUpdate(
            (old) => QuizAttemptsCompanion.custom(
              courseId: Constant(attempt.courseId),
              lectureId: Constant(attempt.lectureId),
              startedAt: Constant(attempt.startedAt.toUtc()),
              finishedAt: Constant(attempt.finishedAt?.toUtc()),
              answers: Constant(
                jsonEncode([for (final a in attempt.answers) a.toJson()]),
              ),
              score: Constant(attempt.score),
              updatedAt: Constant(now),
              deletedAt: const Constant(null),
              dirty: const Constant(true),
            ),
          ),
        );
  }
}

QuizQuestion questionFromRow(QuizQuestionRow row) => QuizQuestion.fromJson({
  'id': row.id,
  'lecture_id': row.lectureId,
  'course_id': row.courseId,
  'question': row.question,
  'options': decodeJsonList(row.options),
  'correct_option_id': row.correctOptionId,
  'explanation': row.explanation,
  'topic': row.topic,
  'concept_id': row.conceptId,
  'bloom_level': row.bloomLevel,
  'difficulty': row.difficulty,
  'citations': decodeJsonList(row.citations),
});

QuizAttempt attemptFromRow(QuizAttemptRow row) => QuizAttempt(
  id: row.id,
  courseId: row.courseId,
  lectureId: row.lectureId,
  startedAt: row.startedAt.toUtc(),
  finishedAt: row.finishedAt?.toUtc(),
  answers: [
    for (final item in decodeJsonList(row.answers))
      if (item is Map<String, Object?>) QuizAnswer.fromJson(item),
  ],
  score: row.score.clamp(0.0, 1.0),
);
