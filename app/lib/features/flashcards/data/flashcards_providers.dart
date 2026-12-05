import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/db/database.dart';
import '../../../core/db/repositories/drift_flashcards_repository.dart';
import '../../demo/data/demo_pack_providers.dart';
import 'demo_flashcards.dart';
import 'flashcards_repository.dart';
import 'review_session.dart';

/// Flashcards and review progress from the local database (#305). In demo
/// mode the demo pack's cards (#121), or the built-in samples without a pack.
final flashcardsRepositoryProvider = Provider<FlashcardsRepository>((ref) {
  final pack = ref.watch(demoPackProvider);
  if (pack == null && !AppConfig.fromEnvironment().demoData) {
    return DriftFlashcardsRepository(ref.watch(appDatabaseProvider));
  }
  final repository = pack != null
      ? InMemoryFlashcardsRepository(cards: pack.flashcards)
      : demoFlashcardsRepository();
  ref.onDispose(repository.dispose);
  return repository;
});

/// Randomness for review log ids; tests override it.
final flashcardsRandomProvider = Provider<Random>((ref) => Random.secure());

/// Clock for scheduling; tests override it.
final flashcardsClockProvider = Provider<DateTime Function()>(
  (ref) =>
      () => DateTime.now().toUtc(),
);

/// Every card of a course with its state.
final courseCardsProvider = StreamProvider.family<List<ScheduledCard>, String>(
  (ref, courseId) =>
      ref.watch(flashcardsRepositoryProvider).watchCourseCards(courseId),
);

/// How many cards of a course can be reviewed now (due plus today's new
/// cards), for the course page button.
final dueCardCountProvider = Provider.family<AsyncValue<int>, String>(
  (ref, courseId) => ref
      .watch(courseCardsProvider(courseId))
      .whenData(
        (cards) => dueCards(cards, ref.read(flashcardsClockProvider)()).length,
      ),
);
