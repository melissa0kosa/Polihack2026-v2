import '../../../core/models/flashcard.dart';
import 'flashcards_repository.dart';

/// Demo cards for the demo lectures (see `courses/data/demo_data.dart`):
/// two already learned and due, one due later, the rest new.
InMemoryFlashcardsRepository demoFlashcardsRepository([DateTime? now]) {
  final at = (now ?? DateTime.now()).toUtc();
  final cards = [
    ...demoCards('demo-ads-0', 'demo-ads'),
    ...demoCards('demo-ads-1', 'demo-ads'),
  ];
  CardState learned(String id, Duration dueIn) => CardState(
    cardId: id,
    phase: CardPhase.review,
    due: at.add(dueIn),
    stability: 3.2,
    difficulty: 5.4,
    scheduledDays: 3,
    reps: 3,
    lastReview: at.subtract(const Duration(days: 3)),
  );
  return InMemoryFlashcardsRepository(
    cards: cards,
    states: [
      learned(cards[0].id, const Duration(hours: -20)),
      learned(cards[1].id, const Duration(hours: -2)),
      learned(cards[2].id, const Duration(days: 2)),
    ],
  );
}

/// Heap flashcards shaped like contracts §3.3 `GET .../flashcards`.
List<Flashcard> demoCards(String lectureId, String courseId) {
  Flashcard c(int n, String front, String back, int slide, String bloom) =>
      Flashcard.fromJson({
        'id': '$lectureId-f$n',
        'lecture_id': lectureId,
        'course_id': courseId,
        'front': front,
        'back': back,
        'concept_id': 'k$n',
        'bloom_level': bloom,
        'citations': [
          {'lecture_id': lectureId, 'slide': slide},
        ],
      });
  return [
    c(
      1,
      'What is the **heap property** of a min-heap?',
      'Every parent is **<=** its children, so the minimum is at the root.',
      6,
      'remember',
    ),
    c(
      2,
      'With 0-based indexing, where are the children of index `i`?',
      'At `2i + 1` and `2i + 2`; the parent is at `(i - 1) ~/ 2`.',
      9,
      'remember',
    ),
    c(
      3,
      'What is the time complexity of `extract-min` in a binary heap?',
      '**O(log n)**: remove the root, move the last element to the root, '
          'then sift it down.',
      18,
      'understand',
    ),
    c(
      4,
      'Why does build-heap run in **O(n)** and not O(n log n)?',
      'Most nodes are near the bottom and sift down only a few levels; the '
          'sum of the heights is O(n).',
      21,
      'analyze',
    ),
    c(
      5,
      'When sifting down, which child do you swap with?',
      'The **smaller** child, so the new parent is <= both children.',
      14,
      'apply',
    ),
  ];
}
