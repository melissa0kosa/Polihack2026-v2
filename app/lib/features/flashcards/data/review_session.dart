import '../../../core/fsrs/fsrs_scheduler.dart';
import '../../../core/models/flashcard.dart';
import 'flashcards_repository.dart';

/// New cards introduced per session, so a freshly processed course does not
/// start with hundreds of cards.
const newCardsPerSession = 20;

/// A card whose next review is sooner than this (a learning step such as
/// 1 or 10 minutes) comes back later in the same session.
const requeueWithin = Duration(hours: 1);

/// Cards to review now: due cards first (most overdue first), then up to
/// [newLimit] new cards in their original order. Cards with an empty side
/// are skipped.
List<ScheduledCard> dueCards(
  List<ScheduledCard> cards,
  DateTime now, {
  int newLimit = newCardsPerSession,
}) {
  final reviewable = cards.where((c) => c.card.isReviewable);
  final due = reviewable.where((c) => !c.isNew && c.state!.isDue(now)).toList()
    ..sort((a, b) => a.state!.due.compareTo(b.state!.due));
  final fresh = reviewable
      .where((c) => c.isNew && (c.state?.isDue(now) ?? true))
      .take(newLimit < 0 ? 0 : newLimit);
  return [...due, ...fresh];
}

/// When the next card that is not due yet becomes due, or null.
DateTime? nextDue(List<ScheduledCard> cards, DateTime now) {
  DateTime? next;
  for (final c in cards) {
    final state = c.state;
    if (!c.card.isReviewable || state == null || state.isDue(now)) continue;
    if (next == null || state.due.isBefore(next)) next = state.due;
  }
  return next;
}

/// One review session over a fixed queue, so data updates (including our own
/// saves) do not reshuffle it.
class ReviewSession {
  ReviewSession(List<ScheduledCard> cards, {required this.startedAt})
    : _queue = [...cards],
      total = cards.length;

  final List<ScheduledCard> _queue;
  final DateTime startedAt;

  /// Cards in the session when it started.
  final int total;

  final Map<ReviewRating, int> ratingCounts = {
    for (final r in ReviewRating.values) r: 0,
  };
  final Set<String> _finished = {};
  int reviews = 0;
  bool flipped = false;

  ScheduledCard? get current => _queue.isEmpty ? null : _queue.first;
  bool get isDone => _queue.isEmpty;

  /// Cards that will not come back in this session.
  int get finishedCards => _finished.length;

  /// Cards still waiting, including ones coming back for another step.
  int get remaining => _queue.length;

  void flip() => flipped = true;

  /// Records the current card's review. Cards on a short learning step go
  /// to the end of the queue with their new state.
  void apply(ReviewOutcome outcome, {required DateTime now}) {
    final card = _queue.removeAt(0);
    reviews++;
    ratingCounts[outcome.log.rating] = ratingCounts[outcome.log.rating]! + 1;
    flipped = false;
    if (outcome.state.due.difference(now) < requeueWithin) {
      _queue.add(ScheduledCard(card.card, outcome.state));
    } else {
      _finished.add(card.card.id);
    }
  }
}
