import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/models/flashcard.dart';

const lectureId = '4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00';

/// The card from the contracts §3.3 `GET .../flashcards` example.
final contractCard = <String, Object?>{
  'id': '7a8b9c0d-1e2f-4a3b-8c4d-5e6f7a8b9c0d',
  'lecture_id': lectureId,
  'course_id': '9d1e7a40-2c3b-4e5f-8a9b-0c1d2e3f4a5b',
  'front': 'What is the time complexity of `extract-min` in a binary heap?',
  'back':
      '**O(log n)**: remove the root, move the last element to the root, '
      'then sift it down.',
  'concept_id': 'k1',
  'bloom_level': 'understand',
  'citations': [
    {'lecture_id': lectureId, 'slide': 18},
  ],
};

void main() {
  group('Flashcard', () {
    test('round-trips the contract example', () {
      final card = Flashcard.fromJson(contractCard);
      expect(card.bloomLevel, BloomLevel.understand);
      expect(card.citations.single.slide, 18);
      expect(card.isReviewable, isTrue);
      expect(card.toJson(), contractCard);
    });

    test('listFromJson skips malformed items', () {
      final cards = Flashcard.listFromJson([
        contractCard,
        {'front': 'no ids'},
        'junk',
        null,
        {...contractCard, 'id': 'second', 'bloom_level': 'memorise'},
      ]);
      expect(cards.map((c) => c.id), [contractCard['id'], 'second']);
      expect(cards.last.bloomLevel, BloomLevel.remember);
      expect(Flashcard.listFromJson(null), isEmpty);
      expect(Flashcard.listFromJson({'flashcards': []}), isEmpty);
    });

    test('a card with an empty side is not reviewable', () {
      expect(
        Flashcard.fromJson({...contractCard, 'back': '  '}).isReviewable,
        isFalse,
      );
      expect(
        Flashcard.fromJson({...contractCard, 'front': null}).isReviewable,
        isFalse,
      );
    });
  });

  group('CardState', () {
    final json = <String, Object?>{
      'card_id': 'c1',
      'state': 'review',
      'due': '2026-12-08T09:00:00.000Z',
      'stability': 4.93,
      'difficulty': 5.1,
      'scheduled_days': 3,
      'reps': 4,
      'lapses': 1,
      'step': null,
      'last_review': '2026-12-05T09:00:00.000Z',
    };

    test('round-trips JSON', () {
      final state = CardState.fromJson(json);
      expect(state.phase, CardPhase.review);
      expect(state.toJson(), json);
    });

    test('new cards: "new" phase, null FSRS values, due now', () {
      final now = DateTime.utc(2026, 12, 5, 12);
      final fresh = CardState.fresh('c2', now);
      expect(fresh.toJson()['state'], 'new');
      expect(fresh.stability, isNull);
      expect(fresh.difficulty, isNull);
      expect(fresh.isDue(now), isTrue);
      expect(CardState.fromJson(fresh.toJson()).phase, CardPhase.fresh);
    });

    test('isDue and unknown phase', () {
      final state = CardState.fromJson({...json, 'state': 'graduated'});
      expect(state.phase, CardPhase.fresh);
      expect(state.isDue(DateTime.utc(2026, 12, 8, 8, 59)), isFalse);
      expect(state.isDue(DateTime.utc(2026, 12, 8, 9)), isTrue);
    });
  });

  group('ReviewLog', () {
    test('round-trips JSON', () {
      final json = <String, Object?>{
        'id': 'r1',
        'card_id': 'c1',
        'rating': 3,
        'state_before': 'learning',
        'reviewed_at': '2026-12-05T09:00:00.000Z',
        'duration_ms': 5400,
      };
      final log = ReviewLog.fromJson(json);
      expect(log.rating, ReviewRating.good);
      expect(log.stateBefore, CardPhase.learning);
      expect(log.toJson(), json);
    });

    test('ratings map 1–4 and reject anything else', () {
      expect(ReviewRating.values.map((r) => r.value), [1, 2, 3, 4]);
      expect(ReviewRating.fromValue(4), ReviewRating.easy);
      expect(ReviewRating.fromValue(0), isNull);
      expect(ReviewRating.fromValue('3'), isNull);
    });
  });
}
