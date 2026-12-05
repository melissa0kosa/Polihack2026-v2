import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/models/quiz.dart';

const lectureId = '4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00';

/// The question from the contracts §3.3 `GET .../quiz` example.
final contractQuestion = <String, Object?>{
  'id': '0c9b8a7d-6e5f-4a3b-9c2d-1e0f9a8b7c6d',
  'lecture_id': lectureId,
  'course_id': '9d1e7a40-2c3b-4e5f-8a9b-0c1d2e3f4a5b',
  'question': 'Where is the smallest element stored in a min-heap?',
  'options': [
    {'id': 'a', 'text': 'At the root'},
    {'id': 'b', 'text': 'In the last leaf'},
    {'id': 'c', 'text': 'In the leftmost leaf'},
    {'id': 'd', 'text': 'It can be anywhere'},
  ],
  'correct_option_id': 'a',
  'explanation': 'The heap property makes every parent <= its children.',
  'topic': 'Heap property',
  'concept_id': 'k1',
  'bloom_level': 'remember',
  'difficulty': 'easy',
  'citations': [
    {'lecture_id': lectureId, 'slide': 6},
  ],
};

QuizAttempt attempt(
  String id,
  DateTime startedAt,
  Map<String, bool> answers, {
  bool finished = true,
}) => QuizAttempt.fromAnswers(
  id: id,
  courseId: 'c',
  startedAt: startedAt,
  finishedAt: finished ? startedAt.add(const Duration(minutes: 5)) : null,
  answers: [
    for (final e in answers.entries)
      QuizAnswer(
        questionId: e.key,
        chosenOptionId: e.value ? 'a' : 'b',
        correct: e.value,
        timeMs: 1000,
      ),
  ],
);

DateTime day(int d) => DateTime.utc(2026, 12, d);

void main() {
  group('QuizQuestion', () {
    test('round-trips the contract example', () {
      final q = QuizQuestion.fromJson(contractQuestion);
      expect(q.options.map((o) => o.id), ['a', 'b', 'c', 'd']);
      expect(q.difficulty, QuizDifficulty.easy);
      expect(q.bloomLevel, BloomLevel.remember);
      expect(q.citations.single.slide, 6);
      expect(q.isAnswerable, isTrue);
      expect(q.toJson(), contractQuestion);
    });

    test('unknown enums fall back; malformed questions are not answerable', () {
      final q = QuizQuestion.fromJson({
        ...contractQuestion,
        'bloom_level': 'memorise',
        'difficulty': 'brutal',
        'correct_option_id': 'z',
      });
      expect(q.bloomLevel, BloomLevel.remember);
      expect(q.difficulty, QuizDifficulty.medium);
      expect(q.isAnswerable, isFalse);

      final noOptions = QuizQuestion.fromJson({
        ...contractQuestion,
        'options': 'oops',
      });
      expect(noOptions.options, isEmpty);
      expect(noOptions.isAnswerable, isFalse);
    });
  });

  group('QuizAttempt', () {
    test('score is the share of correct answers', () {
      final a = attempt('1', day(1), {'q1': true, 'q2': false, 'q3': true});
      expect(a.score, closeTo(2 / 3, 1e-9));
      expect(attempt('2', day(1), {}).score, 0);
    });

    test('round-trips JSON and clamps the score', () {
      final a = attempt('1', day(1), {'q1': true, 'q2': false});
      final json = a.toJson();
      final back = QuizAttempt.fromJson(json);
      expect(back.toJson(), json);
      expect(back.lectureId, isNull);
      expect(QuizAttempt.fromJson({...json, 'score': 7}).score, 1.0);
    });
  });

  group('weakTopics', () {
    const topics = {
      'h1': 'Heaps',
      'h2': 'Heaps',
      's1': 'Sorting',
      'g1': 'Graphs',
    };

    test('topics below 60% are weak, sorted weakest first', () {
      final weak = weakTopics([
        attempt('1', day(1), {
          'h1': true,
          'h2': false,
          's1': false,
          'g1': true,
        }),
      ], topics);
      expect(weak.map((w) => w.topic), ['Sorting', 'Heaps']);
      expect(weak.first.accuracy, 0);
      expect(weak.last.accuracy, 0.5);
    });

    test('exactly 60% is not weak', () {
      final attempts = [
        attempt('1', day(1), {'h1': true, 'h2': true}),
        attempt('2', day(2), {'h1': true, 'h2': false}),
        attempt('3', day(3), {'h1': false}),
      ];
      // 3 of 5 = 0.6 over the last three attempts.
      expect(weakTopics(attempts, topics), isEmpty);
    });

    test('only the last 3 attempts that include the topic count', () {
      final attempts = [
        // Old failures, outside the window.
        attempt('1', day(1), {'s1': false}),
        attempt('2', day(2), {'s1': false}),
        // Recent successes.
        attempt('3', day(3), {'s1': true}),
        attempt('4', day(4), {'s1': true}),
        // Newer attempt without Sorting does not push it out of the window.
        attempt('5', day(5), {'h1': true}),
        attempt('6', day(6), {'s1': false}),
      ];
      // Last three with Sorting: day 6 (wrong), 4 and 3 (right) = 2/3.
      expect(weakTopics(attempts, topics), isEmpty);

      final worse = [
        ...attempts,
        attempt('7', day(7), {'s1': false}),
      ];
      // Last three: day 7, 6 wrong, day 4 right = 1/3.
      expect(weakTopics(worse, topics).single.topic, 'Sorting');
    });

    test('unfinished attempts and unknown questions are ignored', () {
      final weak = weakTopics([
        attempt('1', day(1), {'h1': false}, finished: false),
        attempt('2', day(2), {'unknown': false, 'g1': true}),
      ], topics);
      expect(weak, isEmpty);
      expect(weakTopics(const [], topics), isEmpty);
    });
  });

  test('topicResults counts per topic in question order', () {
    final results = topicResults(
      attempt('1', day(1), {'s1': true, 'h1': false, 'h2': true}),
      const {'h1': 'Heaps', 'h2': 'Heaps', 's1': 'Sorting'},
    );
    expect(results.map((r) => '${r.topic} ${r.correct}/${r.total}'), [
      'Sorting 1/1',
      'Heaps 1/2',
    ]);
  });
}
