import '../../../core/models/quiz.dart';
import 'quiz_repository.dart';

/// Demo questions for the demo lectures (see `courses/data/demo_data.dart`),
/// shown until #13 / #22 are connected.
InMemoryQuizRepository demoQuizRepository() => InMemoryQuizRepository(
  questions: [
    for (final lecture in const [
      'demo-ads-0',
      'demo-ads-1',
      'demo-ads-2',
      'demo-ads-3',
    ])
      ...demoQuestions(lectureId: lecture, courseId: 'demo-ads'),
  ],
  attempts: [
    // One earlier attempt, so the demo already shows a weak topic.
    QuizAttempt.fromAnswers(
      id: 'demo-attempt-1',
      courseId: 'demo-ads',
      lectureId: 'demo-ads-0',
      startedAt: DateTime.utc(2026, 12, 4, 18),
      finishedAt: DateTime.utc(2026, 12, 4, 18, 6),
      answers: const [
        QuizAnswer(
          questionId: 'demo-ads-0-q7',
          chosenOptionId: 'c',
          correct: false,
          timeMs: 21000,
        ),
        QuizAnswer(
          questionId: 'demo-ads-0-q8',
          chosenOptionId: 'a',
          correct: false,
          timeMs: 18000,
        ),
        QuizAnswer(
          questionId: 'demo-ads-0-q1',
          chosenOptionId: 'a',
          correct: true,
          timeMs: 6000,
        ),
      ],
    ),
  ],
);

/// Ten heap questions shaped like contracts §3.3 `GET .../quiz`.
List<QuizQuestion> demoQuestions({
  required String lectureId,
  required String courseId,
}) {
  QuizQuestion q(
    int n,
    String question,
    List<String> options,
    String correct,
    String explanation,
    String topic,
    QuizDifficulty difficulty,
    int slide,
  ) => QuizQuestion.fromJson({
    'id': '$lectureId-q$n',
    'lecture_id': lectureId,
    'course_id': courseId,
    'question': question,
    'options': [
      for (var i = 0; i < options.length; i++)
        {'id': 'abcd'[i], 'text': options[i]},
    ],
    'correct_option_id': correct,
    'explanation': explanation,
    'topic': topic,
    'bloom_level': 'understand',
    'difficulty': difficulty.name,
    'citations': [
      {'lecture_id': lectureId, 'slide': slide},
    ],
  });

  const e = QuizDifficulty.easy;
  const m = QuizDifficulty.medium;
  const h = QuizDifficulty.hard;

  return [
    q(
      1,
      'Where is the smallest element stored in a min-heap?',
      ['At the root', 'In the last leaf', 'In the leftmost leaf', 'Anywhere'],
      'a',
      'The heap property makes every parent <= its children, so the minimum '
          'is at the root. The leftmost leaf is tempting because of BST '
          'intuition, but heaps are not search trees.',
      'Heap property',
      e,
      6,
    ),
    q(
      2,
      'In the array representation, where are the children of index i?',
      ['i + 1 and i + 2', '2i and 2i + 1', '2i + 1 and 2i + 2', 'i / 2'],
      'c',
      'With 0-based indexing the children are at 2i + 1 and 2i + 2. 2i and '
          '2i + 1 is the 1-based version.',
      'Array representation',
      m,
      9,
    ),
    q(
      3,
      'What is the running time of inserting into a binary heap of n items?',
      ['O(1)', 'O(log n)', 'O(n)', 'O(n log n)'],
      'b',
      'The new element sifts up at most the height of the tree, which is '
          'O(log n).',
      'Insert and extract-min',
      e,
      12,
    ),
    q(
      4,
      'During extract-min, which element replaces the root before sifting '
          'down?',
      [
        'The smaller child of the root',
        'The last element of the array',
        'The largest element',
        'A new sentinel value',
      ],
      'b',
      'The last element moves to the root so the tree stays complete, then '
          'it sifts down. Promoting the smaller child directly would leave a '
          'hole.',
      'Insert and extract-min',
      m,
      14,
    ),
    q(
      5,
      'When sifting down, a node is swapped with…',
      ['its left child', 'its larger child', 'its smaller child', 'its parent'],
      'c',
      'In a min-heap you swap with the smaller child so the new parent is '
          '<= both children.',
      'Insert and extract-min',
      m,
      14,
    ),
    q(
      6,
      'Which of these arrays is a valid min-heap?',
      ['[1, 3, 2, 7, 4]', '[3, 1, 2, 7, 4]', '[1, 3, 2, 0, 4]', '[2, 1]'],
      'a',
      'In [1, 3, 2, 7, 4] each parent at i is <= its children at 2i + 1 and '
          '2i + 2. The others have a child smaller than its parent.',
      'Heap property',
      m,
      6,
    ),
    q(
      7,
      'What is the total running time of build-heap on n items?',
      ['O(log n)', 'O(n)', 'O(n log n)', 'O(n²)'],
      'b',
      'Most nodes are near the bottom and sift down only a little; the sum '
          'is O(n). O(n log n) is the tempting upper bound from n sift-downs.',
      'Build-heap',
      h,
      21,
    ),
    q(
      8,
      'Build-heap sifts down nodes in which order?',
      [
        'From the root to the last leaf',
        'From the last non-leaf node back to the root',
        'Only the leaves',
        'In random order',
      ],
      'b',
      'Going from the last non-leaf back to the root makes sure both '
          'subtrees are already heaps when a node sifts down.',
      'Build-heap',
      h,
      20,
    ),
    q(
      9,
      'Which statement about heapsort is true?',
      [
        'It is stable',
        'It needs O(n) extra memory',
        'It runs in O(n log n) and sorts in place',
        'It is O(n) on sorted input',
      ],
      'c',
      'Heapsort is in place and O(n log n) in every case, but it is not '
          'stable.',
      'Heapsort',
      m,
      24,
    ),
    q(
      10,
      'A priority queue is usually implemented with…',
      ['a stack', 'a binary heap', 'a hash table', 'a linked list'],
      'b',
      'A heap gives O(log n) insert and extract-min and O(1) peek, which is '
          'exactly what a priority queue needs.',
      'Heap property',
      e,
      3,
    ),
  ];
}
