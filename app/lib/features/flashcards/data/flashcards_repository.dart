import 'dart:async';

import '../../../core/models/flashcard.dart';

/// A flashcard with the user's FSRS state, or null when it was never shown.
class ScheduledCard {
  const ScheduledCard(this.card, [this.state]);

  final Flashcard card;
  final CardState? state;

  /// The state to review from: a new card is due now.
  CardState stateOr(DateTime now) => state ?? CardState.fresh(card.id, now);

  bool get isNew => state == null || state!.phase == CardPhase.fresh;
}

/// Flashcards and the user's review progress. Streams emit the current value
/// first and again after each change.
///
/// The local database (#13) implements this: flashcards come from the
/// worker (pull only), card states and review logs are written by the app.
abstract interface class FlashcardsRepository {
  /// Cards of every lecture in a course (not deleted), each with its state.
  Stream<List<ScheduledCard>> watchCourseCards(String courseId);

  /// Stores one review: replaces the card's state (by `card_id`) and adds
  /// the log row, together.
  Future<void> saveReview({required CardState state, required ReviewLog log});
}

/// [FlashcardsRepository] kept in memory, for tests and demo data.
class InMemoryFlashcardsRepository implements FlashcardsRepository {
  InMemoryFlashcardsRepository({
    List<Flashcard> cards = const [],
    List<CardState> states = const [],
  }) : _cards = [...cards],
       _states = {for (final s in states) s.cardId: s};

  final List<Flashcard> _cards;
  final Map<String, CardState> _states;
  final List<ReviewLog> _logs = [];
  final _changes = StreamController<void>.broadcast();

  List<ReviewLog> get logs => List.unmodifiable(_logs);
  CardState? stateOf(String cardId) => _states[cardId];

  @override
  Stream<List<ScheduledCard>> watchCourseCards(String courseId) => _watch(
    () => [
      for (final card in _cards)
        if (card.courseId == courseId) ScheduledCard(card, _states[card.id]),
    ],
  );

  @override
  Future<void> saveReview({
    required CardState state,
    required ReviewLog log,
  }) async {
    _states[state.cardId] = state;
    _logs.add(log);
    if (!_changes.isClosed) _changes.add(null);
  }

  Stream<T> _watch<T>(T Function() read) {
    StreamSubscription<void>? sub;
    late final StreamController<T> controller;
    controller = StreamController<T>(
      onListen: () {
        controller.add(read());
        sub = _changes.stream.listen((_) => controller.add(read()));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  Future<void> dispose() => _changes.close();
}
