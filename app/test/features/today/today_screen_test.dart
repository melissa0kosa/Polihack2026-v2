import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/features/today/today_screen.dart';

Future<void> pumpToday(WidgetTester tester, {bool dark = false}) async {
  tester.view.physicalSize = const Size(1400, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.build(dark ? Brightness.dark : Brightness.light),
        home: const TodayScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('schedule: pills, +5/-5 and checking blocks off', (tester) async {
    await pumpToday(tester);

    expect(find.text('45 of 45 min planned'), findsOneWidget);
    expect(find.text('45'), findsOneWidget); // min left

    await tester.tap(find.text('25m'));
    await tester.pumpAndSettle();
    expect(find.text('25 of 25 min planned'), findsOneWidget);

    await tester.tap(find.text('+5m').first);
    await tester.pumpAndSettle();
    expect(find.text('30 min planned (+5)'), findsOneWidget);

    await tester.tap(find.text('-5m').first);
    await tester.tap(find.text('-5m').first);
    await tester.pumpAndSettle();
    expect(find.text('20 min planned (-5)'), findsOneWidget);

    // First block is now 5 min: it cannot go lower.
    final minus = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('-5m').first,
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(minus.onPressed, isNull);

    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.text('15'), findsOneWidget); // 20 planned - 5 done
  });

  testWidgets('flashcards flip with Space and count mastery', (tester) async {
    await pumpToday(tester);

    expect(find.text('QUESTION'), findsOneWidget);
    expect(find.text('0 / 5 mastered'), findsOneWidget);

    await tester.tap(find.text('QUESTION'));
    await tester.pumpAndSettle();
    expect(find.text('ANSWER'), findsOneWidget);

    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 5 mastered'), findsOneWidget);
    expect(find.text('QUESTION'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('ANSWER'), findsOneWidget);

    await tester.tap(find.text('Still learning'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 5 mastered'), findsOneWidget);
  });

  testWidgets('quick quiz gives feedback and a score', (tester) async {
    await pumpToday(tester);

    expect(find.text('1 / 4'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('A').first);
      await tester.pumpAndSettle();
      expect(
        find.textContaining(RegExp(r'^(Correct|Not quite)\.')),
        findsOneWidget,
      );
      await tester.tap(find.text(i == 3 ? 'See score' : 'Next'));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining(' / 4'), findsWidgets);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('renders in dark mode and in a narrow window', (tester) async {
    await pumpToday(tester, dark: true);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(380, 2400);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
