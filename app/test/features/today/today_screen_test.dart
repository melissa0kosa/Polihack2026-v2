import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/features/flashcards/data/demo_flashcards.dart';
import 'package:study_app/features/notes/data/demo_notes.dart';
import 'package:study_app/features/quiz/data/demo_quiz.dart';
import 'package:study_app/features/today/data/today_content.dart';
import 'package:study_app/features/today/today_screen.dart';
import 'package:study_app/features/today/today_tool_screens.dart';

const _large = Size(1400, 1000);

const _lecture = Lecture(
  id: 'l1',
  courseId: 'c1',
  sourceFileId: 'f1',
  title: 'Binary heaps',
  orderIndex: 0,
  status: LectureStatus.ready,
  outputLanguage: 'en',
);

/// A processed lecture with 5 cards and 4 questions.
final fullContent = TodayContent(
  lecture: _lecture,
  note: demoNote('l1'),
  cards: demoCards('l1', 'c1').take(TodayContent.maxCards).toList(),
  questions: demoQuestions(
    lectureId: 'l1',
    courseId: 'c1',
  ).take(TodayContent.maxQuestions).toList(),
);

/// Today and its tool pages on their own router, as the app wires them.
GoRouter todayRouter(String at) => GoRouter(
  initialLocation: at,
  routes: [
    GoRoute(
      path: '/today',
      builder: (_, _) => const TodayScreen(),
      routes: [
        GoRoute(path: 'plan', builder: (_, _) => const TodayPlanScreen()),
        GoRoute(path: 'summary', builder: (_, _) => const TodaySummaryScreen()),
        GoRoute(
          path: 'flashcards',
          builder: (_, _) => const TodayFlashcardsScreen(),
        ),
        GoRoute(path: 'quiz', builder: (_, _) => const TodayQuizScreen()),
      ],
    ),
  ],
);

Future<void> openToday(
  WidgetTester tester, {
  String at = '/today',
  Size size = _large,
  TodayContent? content,
  bool empty = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = todayRouter(at);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        todayContentProvider.overrideWith(
          (ref) async => empty ? null : content ?? fullContent,
        ),
      ],
      child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

Finder upNext(String text) => find.descendant(
  of: find
      .ancestor(
        of: find.textContaining('Next up'),
        matching: find.byType(Container),
      )
      .first,
  matching: find.text(text),
);

Future<void> tapAndSettle(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('menu suggests the first step and lists every tool', (
    tester,
  ) async {
    await openToday(tester);

    expect(find.textContaining('Next up · step 1 of 3'), findsOneWidget);
    expect(upNext('Review flashcards'), findsOneWidget);
    for (final tool in [
      'Plan your session',
      'Lecture summary',
      'Flashcards',
      'Quick quiz',
    ]) {
      expect(find.text(tool), findsOneWidget, reason: tool);
    }
    expect(find.text('Suggested'), findsOneWidget);
    expect(find.text('0 / 5 mastered'), findsOneWidget);
  });

  testWidgets('finishing each tool ticks the plan and moves the suggestion', (
    tester,
  ) async {
    await openToday(tester);

    // 1. Flashcards: master all five.
    await tapAndSettle(tester, find.text('Start'));
    expect(find.text('Question'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      await tapAndSettle(tester, find.text('Got it'));
    }
    expect(find.text('All 5 cards mastered'), findsOneWidget);
    await tapAndSettle(tester, find.byType(BackButton));
    expect(find.text('5 / 5 mastered'), findsOneWidget);
    expect(upNext('Read lecture summary'), findsOneWidget);

    // 2. Summary: mark as read goes back to the menu.
    await tapAndSettle(tester, find.text('Start'));
    expect(find.text('Key takeaways'), findsOneWidget);
    await tapAndSettle(tester, find.text('Mark as read'));
    expect(find.text('Read'), findsOneWidget);
    expect(upNext('Quick quiz'), findsOneWidget);

    // 3. Quiz: answer all four.
    await tapAndSettle(tester, find.text('Start'));
    for (var i = 0; i < 4; i++) {
      await tapAndSettle(tester, find.text('A').first);
      expect(
        find.textContaining(RegExp(r'^(Correct|Not quite)\.')),
        findsOneWidget,
      );
      await tapAndSettle(tester, find.text(i == 3 ? 'See score' : 'Next'));
    }
    expect(find.text('Try again'), findsOneWidget);
    await tapAndSettle(tester, find.byType(BackButton));

    expect(find.text('Session complete'), findsOneWidget);
    expect(find.textContaining('Last score'), findsOneWidget);
    expect(find.textContaining('3 / 3 done'), findsOneWidget);

    await tapAndSettle(tester, find.text('Start a new session'));
    expect(find.textContaining('step 1 of 3'), findsOneWidget);
  });

  testWidgets('plan: pills, +5/-5, ticking and a link to each tool', (
    tester,
  ) async {
    await openToday(tester, at: '/today/plan');

    expect(find.text('45 of 45 min planned'), findsOneWidget);

    await tapAndSettle(tester, find.text('25m'));
    expect(find.text('25 of 25 min planned'), findsOneWidget);

    await tapAndSettle(tester, find.text('+5m').first);
    expect(find.text('30 min planned (+5)'), findsOneWidget);

    await tapAndSettle(tester, find.text('-5m').first);
    await tapAndSettle(tester, find.text('-5m').first);
    expect(find.text('20 min planned (-5)'), findsOneWidget);

    // First block is now 5 min: it cannot go lower.
    final minus = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('-5m').first,
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(minus.onPressed, isNull);

    await tapAndSettle(tester, find.byType(Checkbox).first);
    expect(find.text('15'), findsOneWidget); // 20 planned - 5 done

    await tapAndSettle(tester, find.byTooltip('Open').first);
    expect(find.text('Key takeaways'), findsOneWidget);
  });

  testWidgets('flashcards: still learning keeps the card in the deck', (
    tester,
  ) async {
    await openToday(tester, at: '/today/flashcards');

    await tapAndSettle(tester, find.text('Question'));
    expect(find.text('Answer'), findsOneWidget);
    await tapAndSettle(tester, find.text('Still learning'));
    expect(find.text('0 / 5 mastered'), findsOneWidget);
    expect(find.text('Question'), findsOneWidget);
  });

  testWidgets('wide window: the page grows with it (#366)', (tester) async {
    const full = Size(1920, 1080);
    await openToday(tester, size: full);
    expect(tester.takeException(), isNull);
    // Uses most of the window, not the old 1280 px column (#366).
    final left = tester.getTopLeft(find.textContaining('Next up')).dx;
    expect(left, lessThan((full.width - 1280) / 2));
  });

  testWidgets('menu fits a narrow window', (tester) async {
    await openToday(tester, size: const Size(380, 900));
    expect(tester.takeException(), isNull);
    expect(find.text('Start'), findsOneWidget);
  });

  testWidgets('no lecture ready: tiles and tool pages say so, no sample', (
    tester,
  ) async {
    await openToday(tester, empty: true);

    expect(find.text('No lecture ready yet'), findsNWidgets(3));
    expect(find.text('Binary heaps'), findsNothing);

    for (final page in ['summary', 'flashcards', 'quiz']) {
      await openToday(tester, at: '/today/$page', empty: true);
      expect(find.text('No lecture ready yet'), findsOneWidget, reason: page);
      expect(find.text('Mark as read'), findsNothing, reason: page);
    }
  });

  testWidgets('a lecture without cards or questions shows those as empty', (
    tester,
  ) async {
    final noCards = TodayContent(
      lecture: fullContent.lecture,
      note: null,
      cards: const [],
      questions: const [],
    );
    await openToday(tester, content: noCards);

    expect(find.text('No summary yet'), findsOneWidget);
    expect(find.text('No cards yet'), findsOneWidget);
    expect(find.text('No questions yet'), findsOneWidget);

    await openToday(tester, at: '/today/flashcards', content: noCards);
    expect(find.text('No cards yet'), findsOneWidget);
    expect(find.textContaining('"Binary heaps" has none'), findsOneWidget);
  });

  group('pickTodayLecture', () {
    Lecture lecture(
      String id, {
      LectureStatus status = LectureStatus.ready,
      DateTime? processedAt,
      int order = 0,
    }) => Lecture(
      id: id,
      courseId: 'c1',
      sourceFileId: 'f-$id',
      title: id,
      orderIndex: order,
      status: status,
      outputLanguage: 'en',
      processedAt: processedAt,
    );

    test('null when nothing is ready', () {
      expect(pickTodayLecture(const []), isNull);
      expect(
        pickTodayLecture([
          lecture('a', status: LectureStatus.pending),
          lecture('b', status: LectureStatus.failed),
          lecture('c', status: LectureStatus.processing),
        ]),
        isNull,
      );
    });

    test('the most recently processed ready lecture wins', () {
      final picked = pickTodayLecture([
        lecture('old', processedAt: DateTime.utc(2026, 12, 1)),
        lecture(
          'newest but failed',
          status: LectureStatus.failed,
          processedAt: DateTime.utc(2026, 12, 9),
        ),
        lecture('new', processedAt: DateTime.utc(2026, 12, 5)),
        lecture('never', order: 9),
      ]);
      expect(picked?.id, 'new');
    });

    test('without processed_at: the later lecture, then the id', () {
      expect(
        pickTodayLecture([
          lecture('a', order: 1),
          lecture('b', order: 3),
          lecture('c', order: 2),
        ])?.id,
        'b',
      );
      expect(pickTodayLecture([lecture('x'), lecture('y')])?.id, 'y');
    });
  });
}
