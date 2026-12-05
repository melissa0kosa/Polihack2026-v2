import 'package:drift/drift.dart' show DatabaseConnection, Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/features/settings/data/usage_stats.dart';
import 'package:study_app/features/settings/subscriptions_screen.dart';
import 'package:study_app/features/settings/usage_screen.dart';

void main() {
  late AppDatabase db;
  final now = DateTime(2026, 12, 7, 12);

  setUp(() {
    db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
  });
  tearDown(() => db.close());

  Future<void> seed() async {
    Future<void> lecture(String id, String status, {bool deleted = false}) => db
        .into(db.lectures)
        .insert(
          LecturesCompanion.insert(
            id: id,
            courseId: 'c',
            sourceFileId: 'f$id',
            title: '$id.pdf',
            outputLanguage: 'en',
            status: Value(status),
            deletedAt: Value(deleted ? now : null),
          ),
        );
    await lecture('a', 'ready');
    await lecture('b', 'ready');
    await lecture('c', 'pending');
    await lecture('d', 'processing');
    await lecture('e', 'failed');
    await lecture('gone', 'ready', deleted: true);

    for (var i = 0; i < 3; i++) {
      await db
          .into(db.flashcards)
          .insert(
            FlashcardsCompanion.insert(
              id: 'card$i',
              lectureId: 'a',
              courseId: 'c',
              front: 'Q$i',
              back: 'A$i',
              bloomLevel: 'remember',
            ),
          );
    }
    Future<void> review(String id, DateTime at) => db
        .into(db.reviewLogs)
        .insert(
          ReviewLogsCompanion.insert(
            id: id,
            cardId: 'card0',
            rating: 3,
            stateBefore: 'review',
            reviewedAt: at,
            durationMs: 4000,
          ),
        );
    await review('r1', now.subtract(const Duration(days: 1)));
    await review('r2', now.subtract(const Duration(days: 6)));
    await review('old', now.subtract(const Duration(days: 9)));

    Future<void> quiz(String id, {required bool finished}) => db
        .into(db.quizAttempts)
        .insert(
          QuizAttemptsCompanion.insert(
            id: id,
            courseId: 'c',
            startedAt: now,
            finishedAt: Value(finished ? now : null),
          ),
        );
    await quiz('q1', finished: true);
    await quiz('q2', finished: false);

    Future<void> task(String id, int minutes, DateTime? done) => db
        .into(db.studyTasks)
        .insert(
          StudyTasksCompanion.insert(
            id: id,
            planId: 'p',
            date: '2026-12-06',
            phase: 'learn',
            type: 'learn_lecture',
            estimatedMinutes: 30,
            actualMinutes: Value(minutes),
            doneAt: Value(done),
          ),
        );
    await task('t1', 40, now.subtract(const Duration(days: 2)));
    await task('t2', 35, now.subtract(const Duration(days: 3)));
    await task('t3', 90, now.subtract(const Duration(days: 20)));
    await task('t4', 15, null);
  }

  test('counts from the local database', () async {
    await seed();
    final s = await readUsageStats(db, now: now);
    expect(s.lecturesReady, 2);
    expect(s.lecturesWaiting, 2);
    expect(s.flashcards, 3);
    expect(s.reviewsThisWeek, 2);
    expect(s.quizzesTaken, 1);
    expect(s.minutesThisWeek, 75);
  });

  test('empty database: all zero', () async {
    final s = await readUsageStats(db, now: now);
    expect([
      s.lecturesReady,
      s.lecturesWaiting,
      s.flashcards,
      s.reviewsThisWeek,
      s.quizzesTaken,
      s.minutesThisWeek,
    ], everyElement(0));
  });

  Future<void> pump(WidgetTester tester, Widget screen, {Size? size}) async {
    tester.view.physicalSize = size ?? const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          usageStatsProvider.overrideWith(
            (ref) => Stream.value(
              const UsageStats(
                lecturesReady: 12,
                lecturesWaiting: 196,
                flashcards: 340,
                reviewsThisWeek: 58,
                quizzesTaken: 4,
                minutesThisWeek: 150,
              ),
            ),
          ),
        ],
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('Usage screen shows the numbers', (tester) async {
    await pump(tester, const UsageScreen());
    expect(find.text('2 h 30 min'), findsOneWidget);
    expect(find.text('58'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('196'), findsOneWidget);
    expect(find.text('340'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
  });

  testWidgets('Usage and Subscriptions: no overflow at 320 px', (tester) async {
    await pump(tester, const UsageScreen(), size: const Size(320, 800));
    expect(tester.takeException(), isNull);
    await pump(tester, const SubscriptionsScreen(), size: const Size(320, 800));
    expect(find.text('Free beta'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
