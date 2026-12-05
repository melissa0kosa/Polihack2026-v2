import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_test.dart' as app;

const _large = Size(1400, 1000);

Future<void> openToday(WidgetTester tester, {String at = '/today'}) =>
    app.pumpApp(tester, size: _large, initialLocation: at);

Finder upNext(String text) => find.descendant(
  of: find
      .ancestor(
        of: find.textContaining('SUGGESTED NEXT'),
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

    expect(find.textContaining('SUGGESTED NEXT · STEP 1 OF 3'), findsOneWidget);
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
    expect(find.text('QUESTION'), findsOneWidget);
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
    expect(find.text('KEY TAKEAWAYS'), findsOneWidget);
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
    expect(find.textContaining('STEP 1 OF 3'), findsOneWidget);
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
    expect(find.text('KEY TAKEAWAYS'), findsOneWidget);
  });

  testWidgets('flashcards: still learning keeps the card in the deck', (
    tester,
  ) async {
    await openToday(tester, at: '/today/flashcards');

    await tapAndSettle(tester, find.text('QUESTION'));
    expect(find.text('ANSWER'), findsOneWidget);
    await tapAndSettle(tester, find.text('Still learning'));
    expect(find.text('0 / 5 mastered'), findsOneWidget);
    expect(find.text('QUESTION'), findsOneWidget);
  });

  testWidgets('menu fits a narrow window', (tester) async {
    await app.pumpApp(
      tester,
      size: const Size(380, 900),
      initialLocation: '/today',
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Start'), findsOneWidget);
  });
}
