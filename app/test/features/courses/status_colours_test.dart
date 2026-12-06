import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/features/courses/widgets/lecture_status_badge.dart';

Lecture lecture(LectureStatus s) => Lecture(
  id: 'l',
  courseId: 'c',
  sourceFileId: 'f',
  title: 'L',
  orderIndex: 0,
  status: s,
  outputLanguage: 'en',
);

Color? labelColour(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style?.color;

void main() {
  for (final (name, theme, p) in [
    ('light', AppTheme.light, AppPalette.light),
    ('dark', AppTheme.dark, AppPalette.dark),
  ]) {
    testWidgets('$name: ready is teal, processing amber, failed red, '
        'each with an icon and a label', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Column(
              children: [
                for (final s in [
                  LectureStatus.ready,
                  LectureStatus.processing,
                  LectureStatus.failed,
                ])
                  LectureStatusBadge(lecture: lecture(s)),
              ],
            ),
          ),
        ),
      );
      expect(labelColour(tester, 'Ready'), p.done);
      expect(labelColour(tester, 'Processing'), p.spark);
      expect(
        labelColour(tester, 'Failed: Processing failed'),
        theme.colorScheme.error,
      );
      // Never colour alone: an icon or spinner next to every label.
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byIcon(Icons.error), findsOneWidget);
    });
  }
}
