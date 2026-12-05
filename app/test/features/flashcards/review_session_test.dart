import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/fsrs/fsrs_scheduler.dart';
import 'package:study_app/core/models/flashcard.dart';
import 'package:study_app/features/flashcards/data/flashcards_repository.dart';
import 'package:study_app/features/flashcards/data/review_session.dart';
import 'package:study_app/features/flashcards/widgets/inline_markdown.dart';

final now = DateTime.utc(2026, 12, 5, 12);

Flashcard card(String id, {String front = 'Q', String back = 'A'}) =>
    Flashcard(id: id, lectureId: 'l', courseId: 'c', front: front, back: back);

CardState learned(String id, Duration dueIn) => CardState(
  cardId: id,
  phase: CardPhase.review,
  due: now.add(dueIn),
  stability: 3,
  difficulty: 5,
  scheduledDays: 3,
  reps: 2,
  lastReview: now.subtract(const Duration(days: 3)),
);

void main() {
  group('dueCards', () {
    test('most overdue first, then new cards, skipping empty cards', () {
      final cards = [
        ScheduledCard(card('new1')),
        ScheduledCard(card('later'), learned('later', const Duration(days: 1))),
        ScheduledCard(card('due1'), learned('due1', const Duration(hours: -1))),
        ScheduledCard(card('due2'), learned('due2', const Duration(days: -2))),
        ScheduledCard(card('blank', back: ' ')),
        ScheduledCard(card('new2'), CardState.fresh('new2', now)),
      ];
      expect(dueCards(cards, now).map((c) => c.card.id), [
        'due2',
        'due1',
        'new1',
        'new2',
      ]);
      expect(dueCards(cards, now, newLimit: 1).map((c) => c.card.id), [
        'due2',
        'due1',
        'new1',
      ]);
      expect(dueCards(cards, now, newLimit: -5), hasLength(2));
      expect(dueCards(const [], now), isEmpty);
    });

    test('nextDue is the earliest card not due yet', () {
      final cards = [
        ScheduledCard(card('a'), learned('a', const Duration(days: 3))),
        ScheduledCard(card('b'), learned('b', const Duration(hours: 5))),
        ScheduledCard(card('c'), learned('c', const Duration(hours: -1))),
        ScheduledCard(card('d')),
      ];
      expect(nextDue(cards, now), now.add(const Duration(hours: 5)));
      expect(nextDue([ScheduledCard(card('d'))], now), isNull);
    });
  });

  group('ReviewSession', () {
    final scheduler = FsrsScheduler(fuzz: false);
    ReviewOutcome rate(ReviewSession s, ReviewRating r) => scheduler.review(
      s.current!.stateOr(now),
      r,
      now: now,
      logId: 'log-${s.reviews}',
    );

    test('short learning steps come back, long intervals finish', () {
      final session = ReviewSession([
        ScheduledCard(card('a')),
        ScheduledCard(card('b'), learned('b', Duration.zero)),
      ], startedAt: now);
      expect(session.total, 2);

      session.flip();
      session.apply(rate(session, ReviewRating.again), now: now);
      expect(session.flipped, isFalse);
      expect(session.current!.card.id, 'b');
      expect(session.remaining, 2, reason: 'a comes back after b');

      session.apply(rate(session, ReviewRating.good), now: now);
      expect(session.finishedCards, 1);
      expect(session.current!.card.id, 'a');
      expect(session.current!.state!.phase, CardPhase.learning);

      session.apply(rate(session, ReviewRating.easy), now: now);
      expect(session.isDone, isTrue);
      expect(session.reviews, 3);
      expect(session.finishedCards, 2);
      expect(session.ratingCounts, {
        ReviewRating.again: 1,
        ReviewRating.hard: 0,
        ReviewRating.good: 1,
        ReviewRating.easy: 1,
      });
    });
  });

  test('InMemoryFlashcardsRepository saves state and log', () async {
    final repo = InMemoryFlashcardsRepository(
      cards: [card('a'), card('other')],
    );
    addTearDown(repo.dispose);
    final outcome = FsrsScheduler(fuzz: false).review(
      CardState.fresh('a', now),
      ReviewRating.good,
      now: now,
      logId: 'l1',
    );
    await repo.saveReview(state: outcome.state, log: outcome.log);
    final cards = await repo.watchCourseCards('c').first;
    expect(cards.first.state!.phase, CardPhase.learning);
    expect(cards.first.isNew, isFalse);
    expect(cards.last.isNew, isTrue);
    expect(repo.logs.single.id, 'l1');
    expect(await repo.watchCourseCards('nope').first, isEmpty);
  });

  test('inlineMarkdown renders bold and code, leaves the rest', () {
    const code = TextStyle(fontFamily: 'monospace');
    final span = inlineMarkdown(
      'Cost of `extract-min` is **O(log n)**, not *O(n)*',
      codeStyle: code,
    );
    final parts = span.children!.cast<TextSpan>();
    expect(parts.map((p) => p.text), [
      'Cost of ',
      'extract-min',
      ' is ',
      'O(log n)',
      ', not *O(n)*',
    ]);
    expect(parts[1].style, code);
    expect(parts[3].style!.fontWeight, FontWeight.bold);
    expect(span.toPlainText(), 'Cost of extract-min is O(log n), not *O(n)*');
    expect(
      inlineMarkdown('**unclosed', codeStyle: code).toPlainText(),
      '**unclosed',
    );
    expect(inlineMarkdown('', codeStyle: code).toPlainText(), '');
  });
}
