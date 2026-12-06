import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/features/quiz/widgets/answer_bulb.dart';

BulbPainter painterOf(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(
              find.descendant(
                of: find.byType(AnswerBulb),
                matching: find.byType(CustomPaint),
              ),
            )
            .painter!
        as BulbPainter;

Future<void> pump(
  WidgetTester tester, {
  required bool lit,
  bool still = false,
}) => tester.pumpWidget(
  MaterialApp(
    theme: AppTheme.light,
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: Scaffold(
        body: Center(child: AnswerBulb(lit: lit)),
      ),
    ),
  ),
);

void main() {
  BulbPainter at(bool lit, double t) =>
      BulbPainter(t: t, lit: lit, ink: Colors.black, dark: false);

  test('right: flickers, then glows', () {
    final early = [
      for (final t in [0.08, 0.12, 0.2, 0.24]) at(true, t).glow,
    ];
    expect(
      early.reduce((a, b) => a > b ? a : b) -
          early.reduce((a, b) => a < b ? a : b),
      greaterThan(0.5),
      reason: 'flicker',
    );
    expect(at(true, 1).glow, 1);
    expect(at(true, 1).crack, 0);
  });

  test('wrong: flickers, goes dark and cracks', () {
    expect(at(false, 0.16).glow, greaterThan(0.5));
    expect(at(false, 1).glow, 0);
    expect(at(false, 0.2).crack, 0);
    expect(at(false, 0.35).crack, inExclusiveRange(0, 1));
    expect(at(false, 1).crack, 1);
  });

  testWidgets('plays once and ends lit or broken', (tester) async {
    await pump(tester, lit: true);
    expect(painterOf(tester).t, 0);
    await tester.pump(AnswerBulb.duration ~/ 2);
    expect(painterOf(tester).t, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(painterOf(tester).glow, 1);

    await pump(tester, lit: false);
    await tester.pumpAndSettle();
    expect(painterOf(tester).crack, 1);
  });

  testWidgets('reduced motion shows the end state at once', (tester) async {
    await pump(tester, lit: false, still: true);
    expect(painterOf(tester).t, 1);
    expect(painterOf(tester).crack, 1);
  });

  testWidgets('decorative: nothing for screen readers', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, lit: true);
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel(RegExp('bulb', caseSensitive: false)),
      findsNothing,
    );
    handle.dispose();
  });
}
