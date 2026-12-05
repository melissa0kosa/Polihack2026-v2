import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/models/quiz.dart';
import 'package:study_app/features/quiz/data/quiz_session.dart';

QuizQuestion question(String id, {String correct = 'a', String topic = 'T'}) =>
    QuizQuestion(
      id: id,
      lectureId: 'l',
      courseId: 'c',
      question: 'Q $id',
      options: const [
        QuizOption(id: 'a', text: 'A'),
        QuizOption(id: 'b', text: 'B'),
        QuizOption(id: 'c', text: 'C'),
        QuizOption(id: 'd', text: 'D'),
      ],
      correctOptionId: correct,
      explanation: 'because',
      topic: topic,
    );

void main() {
  group('pickQuizQuestions', () {
    test('takes at most 10, skips unanswerable, shuffles', () {
      final all = [
        for (var i = 0; i < 14; i++) question('q$i'),
        question('bad', correct: 'z'),
      ];
      final picked = pickQuizQuestions(all, Random(1));
      expect(picked, hasLength(quizLength));
      expect(picked.map((q) => q.id), isNot(contains('bad')));
      expect(picked.map((q) => q.id).toSet(), hasLength(quizLength));
      expect(
        pickQuizQuestions(all, Random(2)).map((q) => q.id),
        isNot(orderedEquals(picked.map((q) => q.id))),
      );
    });

    test('empty and all-malformed give no questions', () {
      expect(pickQuizQuestions(const [], Random()), isEmpty);
      expect(
        pickQuizQuestions([question('x', correct: 'z')], Random()),
        isEmpty,
      );
    });
  });

  group('QuizSession', () {
    test('answers, moves on and builds the attempt', () {
      final session = QuizSession([
        question('1'),
        question('2', correct: 'b'),
      ], startedAt: DateTime.utc(2026, 12, 5));
      expect(session.next(), isFalse, reason: 'must answer first');

      session.answer('z', timeMs: 10);
      expect(session.currentAnswer, isNull, reason: 'unknown option');

      session.answer('a', timeMs: 1200);
      session.answer('b', timeMs: 5);
      expect(session.currentAnswer!.chosenOptionId, 'a', reason: 'first wins');
      expect(session.currentAnswer!.correct, isTrue);

      expect(session.next(), isTrue);
      expect(session.isLast, isTrue);
      session.answer('c', timeMs: -3);
      expect(session.currentAnswer!.correct, isFalse);
      expect(session.currentAnswer!.timeMs, 0);
      expect(session.next(), isFalse, reason: 'last question');
      expect(session.isFinished, isTrue);

      final attempt = session.toAttempt(
        id: 'a1',
        courseId: 'c',
        lectureId: 'l',
        finishedAt: DateTime.utc(2026, 12, 5, 0, 5),
      );
      expect(attempt.score, 0.5);
      expect(attempt.answers.map((a) => a.questionId), ['1', '2']);
    });
  });

  test('newUuid is a v4 UUID', () {
    final pattern = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    final ids = {for (var i = 0; i < 50; i++) newUuid()};
    expect(ids, hasLength(50));
    expect(ids.every(pattern.hasMatch), isTrue);
  });
}
