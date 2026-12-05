import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/features/courses/course_detail_screen.dart';
import 'package:study_app/features/onboarding/start_learning_screen.dart';

void main() {
  Future<void> open(WidgetTester tester, String location) async {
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
        child: StudyApp(initialLocation: location),
      ),
    );
    await tester.pump();
  }

  testWidgets('/courses/start opens onboarding, not a course', (tester) async {
    await open(tester, '/courses/start');
    expect(find.byType(StartLearningScreen), findsOneWidget);
    expect(find.byType(CourseDetailScreen), findsNothing);
  });

  testWidgets('other course ids still open the course', (tester) async {
    await open(tester, '/courses/abc');
    expect(find.byType(CourseDetailScreen), findsOneWidget);
  });
}
