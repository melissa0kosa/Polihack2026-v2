import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app.dart';

void main() {
  testWidgets('app starts and shows the placeholder home', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: StudyApp()));

    expect(find.text('Study App'), findsOneWidget);
    expect(find.textContaining('Supabase not configured'), findsOneWidget);
  });
}
