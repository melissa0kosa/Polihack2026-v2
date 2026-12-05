import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fsrs/fsrs.dart' as fsrs;

import '../models/flashcard.dart';

/// The result of reviewing a card: its new state and the log row to store.
typedef ReviewOutcome = ({CardState state, ReviewLog log});

/// FSRS-6 spaced-repetition scheduling (#15), on top of the official
/// `fsrs` package (open-spaced-repetition/dart-fsrs).
///
/// Pure logic, no storage: give it a [CardState] (contracts §2.7) and a
/// rating, get back the next state and a [ReviewLog] (§2.8). The local
/// database (#13) stores both.
///
/// Mapping to the package: a `new` card is the package's learning state at
/// step 0 with no stability or difficulty yet; `reps`, `lapses` and
/// `scheduled_days` are not tracked by the package, so they are kept here.
class FsrsScheduler {
  FsrsScheduler({
    this.desiredRetention = 0.9,
    this.maximumIntervalDays = 36500,
    bool fuzz = true,
  }) : _scheduler = fsrs.Scheduler(
         desiredRetention: desiredRetention,
         maximumInterval: maximumIntervalDays,
         enableFuzzing: fuzz,
       ),
       _exact = fsrs.Scheduler(
         desiredRetention: desiredRetention,
         maximumInterval: maximumIntervalDays,
         enableFuzzing: false,
       );

  /// Probability of remembering a card when it comes due (0.7–0.97 sensible).
  final double desiredRetention;
  final int maximumIntervalDays;

  /// Spreads review intervals slightly at random so cards learned together
  /// do not all come due on the same day.
  final fsrs.Scheduler _scheduler;

  /// Without fuzz, for previews: button labels must not change between
  /// rebuilds.
  final fsrs.Scheduler _exact;

  /// Applies [rating] to [state] at [now].
  ///
  /// [logId] is the new review log's uuid; [durationMs] is how long the user
  /// took to answer.
  ReviewOutcome review(
    CardState state,
    ReviewRating rating, {
    required DateTime now,
    required String logId,
    int durationMs = 0,
  }) {
    final at = now.toUtc();
    final duration = durationMs < 0 ? 0 : durationMs;
    final result = _scheduler.reviewCard(
      _toPackage(state),
      fsrs.Rating.fromValue(rating.value),
      reviewDateTime: at,
      reviewDuration: duration,
    );
    final card = result.card;
    final lapsed =
        state.phase == CardPhase.review && rating == ReviewRating.again;
    return (
      state: CardState(
        cardId: state.cardId,
        phase: _phase(card.state),
        due: card.due,
        stability: card.stability,
        difficulty: card.difficulty,
        scheduledDays: card.state == fsrs.State.review
            ? card.due.difference(at).inDays
            : 0,
        reps: state.reps + 1,
        lapses: state.lapses + (lapsed ? 1 : 0),
        step: card.step,
        lastReview: at,
      ),
      log: ReviewLog(
        id: logId,
        cardId: state.cardId,
        rating: rating,
        stateBefore: state.phase,
        reviewedAt: at,
        durationMs: duration,
      ),
    );
  }

  /// When the card would next be due for each rating, without fuzz.
  /// For the answer buttons ("Again 1m · Hard 6m · Good 10m · Easy 16d").
  Map<ReviewRating, Duration> preview(CardState state, DateTime now) {
    final at = now.toUtc();
    final card = _toPackage(state);
    return {
      for (final rating in ReviewRating.values)
        rating: _exact
            .reviewCard(
              card,
              fsrs.Rating.fromValue(rating.value),
              reviewDateTime: at,
            )
            .card
            .due
            .difference(at),
    };
  }

  /// Probability (0–1) that the user still remembers the card at [now].
  /// Null for a card that was never reviewed.
  double? retrievability(CardState state, DateTime now) {
    if (state.lastReview == null || state.stability == null) return null;
    return _exact.getCardRetrievability(
      _toPackage(state),
      currentDateTime: now.toUtc(),
    );
  }

  static fsrs.Card _toPackage(CardState state) {
    // Stability and difficulty are set together; a row with only one of them
    // is treated as never reviewed instead of crashing the package.
    final reviewed = state.stability != null && state.difficulty != null;
    final packageState = switch (state.phase) {
      CardPhase.fresh || CardPhase.learning => fsrs.State.learning,
      CardPhase.review => fsrs.State.review,
      CardPhase.relearning => fsrs.State.relearning,
    };
    return fsrs.Card(
      cardId: 0, // unused: the package only copies it into its own log
      state: reviewed ? packageState : fsrs.State.learning,
      step: !reviewed
          ? 0
          : packageState == fsrs.State.review
          ? null
          : (state.step ?? 0),
      stability: reviewed ? state.stability : null,
      difficulty: reviewed ? state.difficulty : null,
      due: state.due.toUtc(),
      lastReview: reviewed ? state.lastReview?.toUtc() : null,
    );
  }

  static CardPhase _phase(fsrs.State state) => switch (state) {
    fsrs.State.learning => CardPhase.learning,
    fsrs.State.review => CardPhase.review,
    fsrs.State.relearning => CardPhase.relearning,
  };
}

/// Short label for an interval: "1m", "10m", "3h", "4d", "2mo", "1.5y".
String formatInterval(Duration interval) {
  final minutes = interval.inMinutes;
  if (minutes < 60) return '${minutes < 1 ? 1 : minutes}m';
  if (interval.inHours < 24) return '${interval.inHours}h';
  final days = interval.inDays;
  if (days < 30) return '${days}d';
  if (days < 365) return '${(days / 30).round()}mo';
  final years = days / 365;
  return years >= 10 || years == years.roundToDouble()
      ? '${years.round()}y'
      : '${years.toStringAsFixed(1)}y';
}

/// The app-wide scheduler (default retention 0.9, fuzz on).
final fsrsSchedulerProvider = Provider<FsrsScheduler>((ref) => FsrsScheduler());
