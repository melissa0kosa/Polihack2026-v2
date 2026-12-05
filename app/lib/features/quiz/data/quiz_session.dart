import 'dart:math';

import '../../../core/models/quiz.dart';

/// Questions per quiz (issue #11).
const quizLength = 10;

/// Picks up to [quizLength] answerable questions in random order.
List<QuizQuestion> pickQuizQuestions(
  Iterable<QuizQuestion> questions,
  Random random,
) {
  final answerable = questions.where((q) => q.isAnswerable).toList()
    ..shuffle(random);
  return answerable.take(quizLength).toList();
}

/// Progress through one quiz. Plain Dart so it can be tested without UI.
class QuizSession {
  QuizSession(this.questions, {required this.startedAt})
    : assert(questions.isNotEmpty);

  final List<QuizQuestion> questions;
  final DateTime startedAt;
  final List<QuizAnswer> _answers = [];
  int _index = 0;

  int get index => _index;
  int get length => questions.length;
  QuizQuestion get current => questions[_index];
  List<QuizAnswer> get answers => List.unmodifiable(_answers);

  /// The answer to the current question, or null when not answered yet.
  QuizAnswer? get currentAnswer =>
      _answers.length > _index ? _answers[_index] : null;

  bool get isLast => _index == questions.length - 1;
  bool get isFinished => _answers.length == questions.length;

  /// Records the answer to the current question. Ignored when it is already
  /// answered or [optionId] is not one of its options.
  void answer(String optionId, {required int timeMs}) {
    if (currentAnswer != null) return;
    if (!current.options.any((o) => o.id == optionId)) return;
    _answers.add(
      QuizAnswer(
        questionId: current.id,
        chosenOptionId: optionId,
        correct: optionId == current.correctOptionId,
        timeMs: max(0, timeMs),
      ),
    );
  }

  /// Moves to the next question. Returns false on the last question or when
  /// the current one is not answered.
  bool next() {
    if (currentAnswer == null || isLast) return false;
    _index++;
    return true;
  }

  QuizAttempt toAttempt({
    required String id,
    required String courseId,
    String? lectureId,
    required DateTime finishedAt,
  }) => QuizAttempt.fromAnswers(
    id: id,
    courseId: courseId,
    lectureId: lectureId,
    startedAt: startedAt,
    finishedAt: finishedAt,
    answers: answers,
  );
}

/// A random UUID v4 for new attempts (contracts §1: the app creates ids).
String newUuid([Random? random]) {
  final r = random ?? Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
