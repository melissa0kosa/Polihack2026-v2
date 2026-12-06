import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/fsrs/fsrs_scheduler.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/flashcard.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/flashcards/data/flashcards_providers.dart';
import 'package:study_app/features/flashcards/data/flashcards_repository.dart';

final now = DateTime.utc(2026, 12, 5, 12);

Flashcard card(String id, String front, String back) =>
    Flashcard(id: id, lectureId: 'l1', courseId: 'c', front: front, back: back);

class FailingRepository extends InMemoryFlashcardsRepository {
  FailingRepository({super.cards});

  @override
  Future<void> saveReview({
    required CardState state,
    required ReviewLog log,
  }) async => throw Exception('disk full');
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late InMemoryCoursesRepository courses;
  late InMemoryFlashcardsRepository cards;

  setUp(() {
    courses = InMemoryCoursesRepository(
      courses: const [Course(id: 'c', name: 'Algorithms')],
    );
    cards = InMemoryFlashcardsRepository(
      cards: [
        card('f1', 'What is a **heap**?', 'A complete binary tree'),
        card('f2', 'Cost of `insert`?', 'O(log n)'),
      ],
    );
  });
  tearDown(() async {
    await courses.dispose();
    await cards.dispose();
  });

  Future<void> pumpAt(
    WidgetTester tester,
    String location, {
    FlashcardsRepository? repository,
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          coursesRepositoryProvider.overrideWithValue(courses),
          flashcardsRepositoryProvider.overrideWithValue(repository ?? cards),
          flashcardsClockProvider.overrideWithValue(() => now),
          flashcardsRandomProvider.overrideWithValue(Random(1)),
          fsrsSchedulerProvider.overrideWithValue(FsrsScheduler(fuzz: false)),
        ],
        child: StudyApp(initialLocation: location),
      ),
    );
    await settle(tester);
  }

  Finder rich(String text) => find.text(text, findRichText: true);

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  testWidgets('review with the keyboard, Again comes back, then summary', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/c/review');
    expect(rich('What is a heap?'), findsOneWidget);
    expect(find.text('2 left'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(rich('A complete binary tree'), findsNothing);
    // Labelled sides; no keyboard hint line under the counter.
    expect(find.text('Question'), findsOneWidget);
    expect(find.text('Answer'), findsNothing);
    expect(find.textContaining('Space'), findsNothing);

    // Rating keys do nothing before the answer is shown.
    await key(tester, LogicalKeyboardKey.digit3);
    expect(cards.logs, isEmpty);

    await key(tester, LogicalKeyboardKey.space);
    expect(rich('A complete binary tree'), findsOneWidget);
    expect(find.text('Answer'), findsOneWidget);
    expect(find.text('Again'), findsOneWidget);
    expect(find.text('1m'), findsOneWidget);
    expect(find.text('10m'), findsOneWidget);

    await key(tester, LogicalKeyboardKey.digit4);
    expect(rich('Cost of insert?'), findsOneWidget);
    expect(cards.stateOf('f1')!.phase, CardPhase.review);

    await tester.tap(find.text('Show answer'));
    await settle(tester);
    await key(tester, LogicalKeyboardKey.numpad1);
    expect(rich('Cost of insert?'), findsOneWidget, reason: 'Again repeats');
    expect(find.text('1 left'), findsOneWidget);

    await key(tester, LogicalKeyboardKey.enter);
    await tester.tap(find.byKey(const ValueKey('rate-easy')));
    await settle(tester);

    expect(find.text('Session complete'), findsOneWidget);
    expect(find.text('2 cards · 3 reviews · under a minute'), findsOneWidget);
    expect(find.text('Again 1'), findsOneWidget);
    expect(find.text('Easy 2'), findsOneWidget);
    expect(find.textContaining('Next review in'), findsOneWidget);
    expect(find.textContaining('Keep going'), findsNothing);
    expect(cards.logs.map((l) => l.rating), [
      ReviewRating.easy,
      ReviewRating.again,
      ReviewRating.easy,
    ]);
    expect(cards.logs.map((l) => l.stateBefore), [
      CardPhase.fresh,
      CardPhase.fresh,
      CardPhase.learning,
    ]);

    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.text('Algorithms'), findsWidgets);
  });

  testWidgets('a failed save keeps the card so it can be rated again', (
    tester,
  ) async {
    final failing = FailingRepository(cards: [card('f1', 'Front', 'Back')]);
    addTearDown(failing.dispose);
    await pumpAt(tester, '/courses/c/review', repository: failing);
    await key(tester, LogicalKeyboardKey.space);
    await key(tester, LogicalKeyboardKey.digit3);
    expect(
      find.text('Could not save this review. Rate it again.'),
      findsOneWidget,
    );
    expect(rich('Back'), findsOneWidget);
    expect(find.text('Session complete'), findsNothing);
  });

  testWidgets('no cards in the course', (tester) async {
    cards = InMemoryFlashcardsRepository();
    await pumpAt(tester, '/courses/c/review');
    expect(find.text('No flashcards yet'), findsOneWidget);
  });

  testWidgets('nothing due says when to come back', (tester) async {
    cards = InMemoryFlashcardsRepository(
      cards: [card('f1', 'Front', 'Back')],
      states: [
        CardState(
          cardId: 'f1',
          phase: CardPhase.review,
          due: now.add(const Duration(days: 2)),
          stability: 4,
          difficulty: 5,
          lastReview: now.subtract(const Duration(days: 1)),
        ),
      ],
    );
    await pumpAt(tester, '/courses/c/review');
    expect(find.text('All caught up'), findsOneWidget);
    expect(find.text('The next card is due in 2d.'), findsOneWidget);
  });

  testWidgets('course page shows the due count and opens the review', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/c');
    expect(find.text('Review cards'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.text('Review cards'));
    await settle(tester);
    expect(rich('What is a heap?'), findsOneWidget);
  });

  testWidgets('course page hides the button when nothing is due', (
    tester,
  ) async {
    cards = InMemoryFlashcardsRepository();
    await pumpAt(tester, '/courses/c');
    expect(find.text('Review cards'), findsNothing);
  });

  testWidgets('small window has no overflow', (tester) async {
    cards = InMemoryFlashcardsRepository(
      cards: [card('f1', 'A long question ' * 30, 'A long answer ' * 40)],
    );
    await pumpAt(tester, '/courses/c/review', size: const Size(380, 640));
    await key(tester, LogicalKeyboardKey.space);
    expect(tester.takeException(), isNull);
    await key(tester, LogicalKeyboardKey.digit4);
    expect(find.text('Session complete'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
