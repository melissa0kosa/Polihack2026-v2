import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/features/flashcards/flashcard_review_screen.dart';

void main() {
  testWidgets('/courses/:id/review opens the review screen', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          appDatabaseProvider.overrideWith((ref) {
            final db = AppDatabase(
              DatabaseConnection(
                NativeDatabase.memory(),
                closeStreamsSynchronously: true,
              ),
            );
            ref.onDispose(db.close);
            return db;
          }),
        ],
        child: const StudyApp(initialLocation: '/courses/c1/review'),
      ),
    );
    await tester.pump();
    final screen = tester.widget<FlashcardReviewScreen>(
      find.byType(FlashcardReviewScreen),
    );
    expect(screen.courseId, 'c1');
  });
}
