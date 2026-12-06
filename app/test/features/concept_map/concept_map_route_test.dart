import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/features/concept_map/concept_map_screen.dart';

void main() {
  testWidgets('/courses/:id/concept-map opens the course concept map', (
    tester,
  ) async {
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
        child: const StudyApp(initialLocation: '/courses/c1/concept-map'),
      ),
    );
    await tester.pump();
    final screen = tester.widget<ConceptMapScreen>(
      find.byType(ConceptMapScreen),
    );
    expect(screen.courseId, 'c1');
  });
}
