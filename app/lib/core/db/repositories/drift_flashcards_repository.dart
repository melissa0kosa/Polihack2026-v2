import 'package:drift/drift.dart';

import '../../../features/flashcards/data/flashcards_repository.dart';
import '../../models/flashcard.dart';
import '../database.dart';
import 'drift_notes_repository.dart';

/// [FlashcardsRepository] on the local database (#305).
///
/// Flashcards are written by the worker (pull only); card states and review logs are written
/// here and marked dirty, so sync pushes them (contracts §2.7, §2.8). Soft-deleted cards are
/// hidden: after re-processing a lecture the worker soft-deletes the old ones (contracts §3.3).
/// Cards of a deleted lecture are hidden too, as a removed lecture keeps its cards' rows.
class DriftFlashcardsRepository implements FlashcardsRepository {
  DriftFlashcardsRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? (() => DateTime.now().toUtc());

  final AppDatabase _db;
  final DateTime Function() _clock;

  @override
  Stream<List<ScheduledCard>> watchCourseCards(String courseId) {
    final card = _db.flashcards;
    final state = _db.cardStates;
    final lecture = _db.lectures;
    final query =
        _db.select(card).join([
            leftOuterJoin(
              state,
              state.cardId.equalsExp(card.id) & state.deletedAt.isNull(),
            ),
            leftOuterJoin(lecture, lecture.id.equalsExp(card.lectureId)),
          ])
          ..where(
            card.courseId.equals(courseId) &
                card.deletedAt.isNull() &
                lecture.deletedAt.isNull(),
          )
          ..orderBy([
            OrderingTerm(expression: lecture.orderIndex),
            OrderingTerm(expression: card.createdAt),
            OrderingTerm(expression: card.id),
          ]);
    return query.watch().map(
      (rows) => [
        for (final row in rows)
          ScheduledCard(
            flashcardFromRow(row.readTable(card)),
            _stateOrNull(row.readTableOrNull(state)),
          ),
      ],
    );
  }

  /// Replaces the card's state (by `card_id`) and adds the log row in one transaction, both
  /// marked for sync.
  @override
  Future<void> saveReview({
    required CardState state,
    required ReviewLog log,
  }) async {
    final now = _clock();
    final companion = CardStatesCompanion(
      cardId: Value(state.cardId),
      state: Value(state.phase.json),
      due: Value(state.due.toUtc()),
      stability: Value(state.stability),
      difficulty: Value(state.difficulty),
      scheduledDays: Value(state.scheduledDays),
      reps: Value(state.reps),
      lapses: Value(state.lapses),
      step: Value(state.step),
      lastReview: Value(state.lastReview?.toUtc()),
      updatedAt: Value(now),
      deletedAt: const Value(null),
      dirty: const Value(true),
    );
    await _db.transaction(() async {
      await _db
          .into(_db.cardStates)
          .insert(companion, onConflict: DoUpdate((_) => companion));
      await _db
          .into(_db.reviewLogs)
          .insertOnConflictUpdate(
            ReviewLogsCompanion.insert(
              id: log.id,
              cardId: log.cardId,
              rating: log.rating.value,
              stateBefore: log.stateBefore.json,
              reviewedAt: log.reviewedAt.toUtc(),
              durationMs: log.durationMs,
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
    });
  }
}

Flashcard flashcardFromRow(FlashcardRow row) => Flashcard.fromJson({
  'id': row.id,
  'lecture_id': row.lectureId,
  'course_id': row.courseId,
  'front': row.front,
  'back': row.back,
  'concept_id': row.conceptId,
  'bloom_level': row.bloomLevel,
  'citations': decodeJsonList(row.citations),
});

CardState? _stateOrNull(CardStateRow? row) => row == null
    ? null
    : CardState(
        cardId: row.cardId,
        phase: CardPhase.fromJson(row.state),
        due: row.due.toUtc(),
        stability: row.stability,
        difficulty: row.difficulty,
        scheduledDays: row.scheduledDays,
        reps: row.reps,
        lapses: row.lapses,
        step: row.step,
        lastReview: row.lastReview?.toUtc(),
      );
