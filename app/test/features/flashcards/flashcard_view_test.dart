import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/models/flashcard.dart';
import 'package:study_app/features/flashcards/widgets/flashcard_view.dart';

void main() {
  const card = Flashcard(
    id: 'f1',
    lectureId: 'l1',
    courseId: 'c',
    front: 'What is a heap?',
    back: 'A complete binary tree with the heap property.',
  );

  Future<Rect> questionRect(
    WidgetTester tester, {
    required bool flipped,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 600,
              child: FlashcardView(card: card, flipped: flipped, onFlip: () {}),
            ),
          ),
        ),
      ),
    );
    final box = tester.getRect(find.byType(FlashcardView));
    final text = tester.getRect(find.textContaining('What is a heap?'));
    return text.shift(-box.topLeft);
  }

  testWidgets('the question is centred in the card before the flip', (
    tester,
  ) async {
    final q = await questionRect(tester, flipped: false);
    expect(q.center.dy, closeTo(300, 2));
    expect(q.center.dx, closeTo(200, 2));
    final text = tester.widget<RichText>(
      find
          .descendant(
            of: find.byType(FlashcardView),
            matching: find.byType(RichText),
          )
          .first,
    );
    expect(text.textAlign, TextAlign.center);
  });

  testWidgets(
    'after the flip the question stays at the top with the answer below',
    (tester) async {
      final q = await questionRect(tester, flipped: true);
      expect(q.top, lessThan(80));
      expect(find.textContaining('complete binary tree'), findsOneWidget);
    },
  );
}
