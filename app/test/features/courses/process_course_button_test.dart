import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/watcher/processing_selection.dart';
import 'package:study_app/features/courses/widgets/process_course_button.dart';

Lecture lecture(String id, LectureStatus status) => Lecture(
  id: id,
  courseId: 'm',
  sourceFileId: 'f-$id',
  title: '$id.pdf',
  orderIndex: 0,
  status: status,
  outputLanguage: 'en',
);

const moodle = Course(id: 'm', name: 'Algorithms', source: CourseSource.moodle);
const folder = Course(id: 'm', name: 'Algorithms', source: CourseSource.folder);

void main() {
  late Directory dir;
  late ProcessingSelection selection;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('process_course_test');
    selection = ProcessingSelection(
      directory: () async => dir,
      inferred: () async => <String>{},
    );
  });
  tearDown(() async {
    await selection.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<void> pump(
    WidgetTester tester,
    Course course,
    List<Lecture>? l,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [processingSelectionProvider.overrideWithValue(selection)],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: ProcessCourseButton(course: course, lectures: l),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }

  testWidgets('a waiting Moodle course can be chosen, then the button goes', (
    tester,
  ) async {
    await pump(tester, moodle, [lecture('a', LectureStatus.pending)]);
    expect(find.text('Process'), findsOneWidget);

    await tester.tap(find.text('Process'));
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    expect(find.text('Process'), findsNothing);
    expect((await tester.runAsync(selection.load))!, contains('m'));
  });

  testWidgets('nothing for chosen, non-Moodle or finished courses', (
    tester,
  ) async {
    await tester.runAsync(() => selection.setChosen('m', chosen: true));
    await pump(tester, moodle, [lecture('a', LectureStatus.pending)]);
    expect(find.text('Process'), findsNothing);

    await tester.runAsync(() => selection.setChosen('m', chosen: false));
    await pump(tester, folder, [lecture('a', LectureStatus.pending)]);
    expect(find.text('Process'), findsNothing);

    await pump(tester, moodle, [lecture('a', LectureStatus.ready)]);
    expect(find.text('Process'), findsNothing);

    await pump(tester, moodle, null);
    expect(find.text('Process'), findsNothing);
  });

  test('waits()', () {
    final pending = [lecture('a', LectureStatus.pending)];
    expect(ProcessCourseButton.waits(moodle, pending, {}), isTrue);
    expect(ProcessCourseButton.waits(moodle, pending, {'m'}), isFalse);
    expect(ProcessCourseButton.waits(folder, pending, {}), isFalse);
  });
}
