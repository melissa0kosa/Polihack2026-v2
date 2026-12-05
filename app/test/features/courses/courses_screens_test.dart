import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/features/courses/course_detail_screen.dart';
import 'package:study_app/features/courses/courses_screen.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/courses/widgets/course_color.dart';

const ads = Course(
  id: 'ads',
  name: 'Algorithms',
  code: 'ADS-101',
  color: '#3B82F6',
);
const empty = Course(id: 'empty', name: 'Empty course');

Lecture lecture(
  int index,
  LectureStatus status, {
  int? minutes,
  String? errorCode,
}) => Lecture(
  id: 'ads-$index',
  courseId: 'ads',
  sourceFileId: 'f$index',
  title: 'Lecture ${index + 1}',
  orderIndex: index,
  status: status,
  outputLanguage: 'en',
  estimatedMinutes: minutes,
  errorCode: errorCode,
);

/// Pumps a few frames. pumpAndSettle would never finish while a processing
/// spinner animates.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> pumpApp(
  WidgetTester tester, {
  required List<Object> overrides,
  String location = '/courses',
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: overrides.cast(),
      child: StudyApp(initialLocation: location),
    ),
  );
  await settle(tester);
}

void main() {
  late InMemoryCoursesRepository repo;

  setUp(() {
    repo = InMemoryCoursesRepository(
      courses: const [ads, empty],
      lectures: [
        lecture(2, LectureStatus.processing),
        lecture(0, LectureStatus.ready, minutes: 38),
        lecture(1, LectureStatus.failed, errorCode: 'extraction_failed'),
        lecture(3, LectureStatus.queued),
        lecture(4, LectureStatus.pending),
      ],
    );
  });
  tearDown(() => repo.dispose());

  List<Object> withRepo() => [
    coursesRepositoryProvider.overrideWithValue(repo),
  ];

  testWidgets('loading state while courses are loading', (tester) async {
    final never = StreamController<List<Course>>();
    addTearDown(never.close);
    await pumpApp(
      tester,
      overrides: [
        ...withRepo(),
        coursesProvider.overrideWith((ref) => never.stream),
      ],
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('error state with retry', (tester) async {
    var calls = 0;
    await pumpApp(
      tester,
      overrides: [
        ...withRepo(),
        coursesProvider.overrideWith((ref) {
          calls++;
          return Stream.error(Exception('db is down'));
        }),
      ],
    );
    expect(find.text('Could not load courses'), findsOneWidget);
    expect(calls, 1);

    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(calls, 2);
  });

  testWidgets('empty state starts onboarding', (tester) async {
    final none = InMemoryCoursesRepository();
    addTearDown(none.dispose);
    await pumpApp(
      tester,
      overrides: [coursesRepositoryProvider.overrideWithValue(none)],
    );
    expect(find.text('No courses yet'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);

    await tester.tap(find.text('Start learning a subject'));
    await settle(tester);
    expect(find.text('What do you want to learn?'), findsOneWidget);
  });

  testWidgets('lists courses with a lecture summary', (tester) async {
    await pumpApp(tester, overrides: withRepo());
    expect(find.text('Algorithms'), findsOneWidget);
    expect(find.text('Empty course'), findsOneWidget);
    expect(find.text('ADS-101'), findsOneWidget);
    expect(find.text('5 lectures · 2 processing · 1 failed'), findsOneWidget);
    expect(find.text('0 lectures'), findsOneWidget);
    expect(find.text('Demo data'), findsNothing);
  });

  testWidgets('course detail lists lectures in order with status', (
    tester,
  ) async {
    await pumpApp(tester, overrides: withRepo());
    await tester.tap(find.text('Algorithms'));
    await settle(tester);

    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Algorithms'),
      ),
      findsOneWidget,
    );
    final titles = tester
        .widgetList<ListTile>(
          find.descendant(
            of: find.byType(CourseDetailScreen),
            matching: find.byType(ListTile),
          ),
        )
        .map((t) => ((t.title! as Text).data))
        .toList();
    expect(titles, [for (var i = 1; i <= 5; i++) 'Lecture $i']);

    expect(find.text('Ready · ~38 min'), findsOneWidget);
    expect(find.text('Failed: The file could not be read'), findsOneWidget);
    expect(find.text('Processing'), findsOneWidget);
    expect(find.text('Queued'), findsOneWidget);
    expect(find.text('Not uploaded yet'), findsOneWidget);
  });

  testWidgets('status updates live', (tester) async {
    await pumpApp(tester, overrides: withRepo(), location: '/courses/ads');
    expect(find.text('Processing'), findsOneWidget);

    repo.upsertLecture(lecture(2, LectureStatus.ready, minutes: 45));
    await settle(tester);
    expect(find.text('Processing'), findsNothing);
    expect(find.text('Ready · ~45 min'), findsOneWidget);
  });

  testWidgets('course without lectures shows an empty state', (tester) async {
    await pumpApp(tester, overrides: withRepo(), location: '/courses/empty');
    expect(find.text('No lectures yet'), findsOneWidget);
  });

  testWidgets('unknown course shows not found with a way back', (tester) async {
    await pumpApp(tester, overrides: withRepo(), location: '/courses/nope');
    expect(find.text('Course not found'), findsOneWidget);

    await tester.tap(find.text('Back to Courses'));
    await settle(tester);
    expect(find.text('Algorithms'), findsOneWidget);
  });

  testWidgets('error loading lectures shows retry', (tester) async {
    await pumpApp(
      tester,
      overrides: [
        ...withRepo(),
        lecturesProvider('ads')
            .overrideWith((ref) => Stream.error(Exception('boom'))),
      ],
      location: '/courses/ads',
    );
    expect(find.text('Could not load this course'), findsOneWidget);
  });

  test('lectureSummary', () {
    expect(lectureSummary(const []), '0 lectures');
    expect(lectureSummary([lecture(0, LectureStatus.ready)]), '1 lecture');
  });

  test('courseColor parses hex and falls back on bad input', () {
    const fallback = Color(0xFF000000);
    expect(courseColor('#3B82F6', fallback), const Color(0xFF3B82F6));
    expect(courseColor('3B82F6', fallback), const Color(0xFF3B82F6));
    for (final bad in [null, '', '#FFF', '#GGGGGG', '#3B82F6AA']) {
      expect(courseColor(bad, fallback), fallback, reason: '$bad');
    }
  });
}
