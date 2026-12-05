import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/features/chat/chat_screen.dart';

void main() {
  Future<ChatScreen> open(WidgetTester tester, String location) async {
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
    return tester.widget<ChatScreen>(find.byType(ChatScreen));
  }

  testWidgets('/courses/:id/chat asks the whole course', (tester) async {
    final screen = await open(tester, '/courses/c1/chat');
    expect(screen.courseId, 'c1');
    expect(screen.lectureId, isNull);
  });

  testWidgets('?lecture= asks one lecture', (tester) async {
    final screen = await open(tester, '/courses/c1/chat?lecture=l2');
    expect(screen.lectureId, 'l2');
  });
}
