import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/repositories/drift_flashcards_repository.dart';
import 'package:study_app/core/models/flashcard.dart';
import 'package:study_app/features/flashcards/data/flashcards_providers.dart';
import 'package:study_app/features/flashcards/data/review_session.dart';

void main() {
  late AppDatabase db;
  late DriftFlashcardsRepository repository;
  final now = DateTime.utc(2026, 12, 6, 9);

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repository = DriftFlashcardsRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<void> addLecture(
    String id,
    String courseId,
    int order, {
    DateTime? deletedAt,
  }) => db
      .into(db.lectures)
      .insert(
        LecturesCompanion.insert(
          id: id,
          courseId: courseId,
          sourceFileId: 'sf-$id',
          title: 'Lecture $id',
          orderIndex: Value(order),
          status: const Value('ready'),
          outputLanguage: 'en',
          deletedAt: Value(deletedAt),
        ),
      );

  Future<void> addCard(
    String id,
    String lectureId,
    String courseId, {
    DateTime? deletedAt,
    String front = 'Question?',
  }) => db
      .into(db.flashcards)
      .insert(
        FlashcardsCompanion.insert(
          id: id,
          lectureId: lectureId,
          courseId: courseId,
          front: front,
          back: 'Answer.',
          bloomLevel: 'understand',
          citations: const Value('[{"lecture_id":"l1","slide":3}]'),
          deletedAt: Value(deletedAt),
        ),
      );

  ReviewLog log(
    String id,
    String cardId, {
    ReviewRating rating = ReviewRating.good,
  }) => ReviewLog(
    id: id,
    cardId: cardId,
    rating: rating,
    stateBefore: CardPhase.fresh,
    reviewedAt: now,
    durationMs: 4200,
  );

  CardState reviewed(String cardId, {int reps = 1}) => CardState(
    cardId: cardId,
    phase: CardPhase.review,
    due: now.add(const Duration(days: 3)),
    stability: 3.1,
    difficulty: 5.2,
    scheduledDays: 3,
    reps: reps,
    step: null,
    lastReview: now,
  );

  test('a course without cards gives an empty list', () async {
    expect(await repository.watchCourseCards('c1').first, isEmpty);
  });

  test(
    'lists the course\'s live cards in lecture order, new ones without state',
    () async {
      await addLecture('l1', 'c1', 1);
      await addLecture('l0', 'c1', 0);
      await addLecture('gone', 'c1', 2, deletedAt: now);
      await addLecture('other', 'c2', 0);
      await addCard('k1', 'l1', 'c1');
      await addCard('k0', 'l0', 'c1');
      await addCard(
        'old',
        'l0',
        'c1',
        deletedAt: now,
      ); // replaced by re-processing
      await addCard('k-gone', 'gone', 'c1'); // its lecture was removed
      await addCard('k-other', 'other', 'c2');

      final cards = await repository.watchCourseCards('c1').first;

      expect(cards.map((c) => c.card.id), ['k0', 'k1']);
      expect(cards.every((c) => c.isNew && c.state == null), isTrue);
      final first = cards.first.card;
      expect(first.courseId, 'c1');
      expect(first.bloomLevel, BloomLevel.understand);
      expect(first.citations.single.slide, 3);
    },
  );

  test('new cards are due, so the course shows "Review cards"', () async {
    await addLecture('l1', 'c1', 0);
    await addCard('k1', 'l1', 'c1');
    await addCard('blank', 'l1', 'c1', front: '  '); // not reviewable

    final cards = await repository.watchCourseCards('c1').first;

    expect(dueCards(cards, now).map((c) => c.card.id), ['k1']);
  });

  test('saveReview stores the state and the log, marked for sync', () async {
    await addLecture('l1', 'c1', 0);
    await addCard('k1', 'l1', 'c1');

    await repository.saveReview(state: reviewed('k1'), log: log('r1', 'k1'));

    final state = await db.select(db.cardStates).getSingle();
    expect(state.cardId, 'k1');
    expect(state.state, 'review');
    expect(state.due, now.add(const Duration(days: 3)));
    expect(state.stability, 3.1);
    expect(state.difficulty, 5.2);
    expect(state.reps, 1);
    expect(state.lastReview, now);
    expect(state.updatedAt, now);
    expect(state.dirty, isTrue);

    final entry = await db.select(db.reviewLogs).getSingle();
    expect(entry.id, 'r1');
    expect(entry.cardId, 'k1');
    expect(entry.rating, ReviewRating.good.value);
    expect(entry.stateBefore, 'new');
    expect(entry.durationMs, 4200);
    expect(entry.dirty, isTrue);

    final cards = await repository.watchCourseCards('c1').first;
    expect(cards.single.isNew, isFalse);
    expect(cards.single.state!.phase, CardPhase.review);
    expect(cards.single.state!.isDue(now), isFalse);
  });

  test('a second review replaces the state and adds a second log', () async {
    await addLecture('l1', 'c1', 0);
    await addCard('k1', 'l1', 'c1');

    await repository.saveReview(state: reviewed('k1'), log: log('r1', 'k1'));
    await repository.saveReview(
      state: reviewed('k1', reps: 2),
      log: log('r2', 'k1', rating: ReviewRating.easy),
    );

    final states = await db.select(db.cardStates).get();
    expect(states.single.reps, 2);
    expect((await db.select(db.reviewLogs).get()).map((l) => l.id), [
      'r1',
      'r2',
    ]);
  });

  test('the stream emits again after a review', () async {
    await addLecture('l1', 'c1', 0);
    await addCard('k1', 'l1', 'c1');

    final emitted = repository
        .watchCourseCards('c1')
        .map((cards) => cards.single.isNew)
        .take(2)
        .toList();
    await pumpEventQueue();
    await repository.saveReview(state: reviewed('k1'), log: log('r1', 'k1'));

    expect(await emitted, [true, false]);
  });

  test('outside demo mode the provider reads the local database', () {
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);

    expect(
      container.read(flashcardsRepositoryProvider),
      isA<DriftFlashcardsRepository>(),
    );
  });
}
