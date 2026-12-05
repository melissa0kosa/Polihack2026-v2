import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/models/flashcard.dart';
import 'package:study_app/features/flashcards/widgets/flashcard_view.dart';
import 'package:study_app/features/flashcards/widgets/flourish.dart';

void main() {
  const card = Flashcard(
    id: 'c1',
    lectureId: 'l',
    courseId: 'c',
    front: 'Heap insert?',
    back: 'O(log n)',
  );

  Future<void> pump(WidgetTester tester, Size size, {bool flipped = false}) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.light),
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: FlashcardView(
                  card: card,
                  flipped: flipped,
                  onFlip: () {},
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('a flourish above and below the card text', (tester) async {
    await pump(tester, const Size(800, 600), flipped: true);
    final flourishes = find.byType(Flourish);
    expect(flourishes, findsNWidgets(2));

    final top = tester.getRect(flourishes.first);
    final bottom = tester.getRect(flourishes.last);
    final front = tester.getRect(find.text('Heap insert?'));
    final back = tester.getRect(find.text('O(log n)'));
    expect(top.bottom, lessThanOrEqualTo(front.top));
    expect(bottom.top, greaterThan(back.bottom));
    expect(tester.widget<Flourish>(flourishes.last).upsideDown, isTrue);
  });

  testWidgets('decorative: not read out, taps still flip', (tester) async {
    final handle = tester.ensureSemantics();
    var flips = 0;
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: FlashcardView(
                  card: card,
                  flipped: false,
                  onFlip: () => flips++,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byType(Flourish).first, warnIfMissed: false);
    expect(flips, 1);
    expect(find.bySemanticsLabel(RegExp('star|flourish')), findsNothing);
    handle.dispose();
  });

  testWidgets('small window: no overflow', (tester) async {
    await pump(tester, const Size(320, 360), flipped: true);
    expect(tester.takeException(), isNull);
  });
}
