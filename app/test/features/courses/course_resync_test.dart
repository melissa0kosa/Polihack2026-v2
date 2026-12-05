import 'dart:async';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/features/courses/data/course_resync.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';

const folderCourse = Course(
  id: 'f',
  name: 'Algorithms',
  source: CourseSource.folder,
  folderPath: r'C:\Teams\Algorithms',
);
const manualCourse = Course(id: 'x', name: 'Notes');

void main() {
  group('messages', () {
    String course(ResyncResult r) => resyncMessage(r, lecture: false);

    test('found, changed, retried, up to date', () {
      expect(course(const ResyncResult()), 'Up to date.');
      expect(
        course(const ResyncResult(newLectures: 1)),
        '1 new lecture found.',
      );
      expect(
        course(const ResyncResult(newLectures: 3, updatedLectures: 2)),
        '3 new lectures found. 2 lectures changed, processing again.',
      );
      expect(
        resyncMessage(const ResyncResult(retried: true), lecture: true),
        'Processing again.',
      );
    });

    test('every problem has its own message', () {
      final messages = {
        for (final p in ResyncProblem.values)
          p: course(ResyncResult(problem: p)),
      };
      expect(messages.values.toSet(), hasLength(ResyncProblem.values.length));
      expect(messages[ResyncProblem.moodleSignIn], contains('Sign in'));
      expect(
        messages[ResyncProblem.notOnThisDevice],
        contains('another computer'),
      );
      expect(
        resyncMessage(
          const ResyncResult(problem: ResyncProblem.notFound),
          lecture: true,
        ),
        'This lecture no longer exists.',
      );
    });

    test('a cloud problem keeps what was found', () {
      expect(
        course(
          const ResyncResult(
            newLectures: 2,
            problem: ResyncProblem.cloudFailed,
          ),
        ),
        '2 new lectures found. Could not sync with your account; it will '
        'try again by itself.',
      );
    });
  });

  group('Resync buttons', () {
    late InMemoryCoursesRepository courses;
    late AppDatabase db;

    setUp(() {
      db = AppDatabase(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );
      courses = InMemoryCoursesRepository(
        courses: const [folderCourse, manualCourse],
        lectures: const [
          Lecture(
            id: 'l1',
            courseId: 'f',
            sourceFileId: 's1',
            title: 'Heaps.pdf',
            orderIndex: 0,
            status: LectureStatus.failed,
            outputLanguage: 'en',
            errorCode: 'extraction_failed',
          ),
        ],
      );
    });
    tearDown(() async {
      await courses.dispose();
      await db.close();
    });

    Future<void> pumpAt(
      WidgetTester tester,
      String location,
      CourseResync? resync,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            coursesRepositoryProvider.overrideWithValue(courses),
            courseResyncProvider.overrideWithValue(resync),
          ],
          child: StudyApp(initialLocation: location),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> finish(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('course: progress, then the result', (tester) async {
      final done = Completer<ResyncResult>();
      final fake = _FakeResync(course: (_) => done.future);
      await pumpAt(tester, '/courses/f', fake);

      await tester.tap(find.text('Resync'));
      await tester.pump();
      expect(find.text('Checking…'), findsOneWidget);
      // Disabled while running: a second tap does nothing.
      await tester.tap(find.text('Checking…'));
      await tester.pump();
      expect(fake.courses, ['f']);

      done.complete(const ResyncResult(newLectures: 2));
      await finish(tester);
      expect(find.text('2 new lectures found.'), findsOneWidget);
      expect(find.text('Resync'), findsOneWidget);
    });

    testWidgets('course: a problem is explained', (tester) async {
      await pumpAt(
        tester,
        '/courses/f',
        _FakeResync(
          course: (_) async =>
              const ResyncResult(problem: ResyncProblem.fileMissing),
        ),
      );
      await tester.tap(find.text('Resync'));
      await finish(tester);
      expect(find.textContaining('Folder or file not found'), findsOneWidget);
    });

    testWidgets('lecture page resyncs that lecture', (tester) async {
      final fake = _FakeResync(
        lecture: (_) async => const ResyncResult(retried: true),
      );
      await pumpAt(tester, '/courses/f/lectures/l1', fake);
      await tester.tap(find.text('Resync'));
      await finish(tester);
      expect(fake.lectures, ['l1']);
      expect(fake.courses, isEmpty);
      expect(find.text('Processing again.'), findsOneWidget);
    });

    testWidgets('an unexpected error says so', (tester) async {
      await pumpAt(
        tester,
        '/courses/f',
        _FakeResync(course: (_) async => throw StateError('db')),
      );
      await tester.tap(find.text('Resync'));
      await finish(tester);
      expect(find.text('Could not resync. Try again.'), findsOneWidget);
    });

    testWidgets('hidden for a course without a source', (tester) async {
      await pumpAt(tester, '/courses/x', _FakeResync());
      expect(find.text('Resync'), findsNothing);
    });

    testWidgets('hidden in demo mode (no resync)', (tester) async {
      await pumpAt(tester, '/courses/f', null);
      expect(find.text('Resync'), findsNothing);
      await pumpAt(tester, '/courses/f/lectures/l1', null);
      expect(find.text('Resync'), findsNothing);
    });
  });
}

class _FakeResync implements CourseResync {
  _FakeResync({
    Future<ResyncResult> Function(String)? course,
    Future<ResyncResult> Function(String)? lecture,
  }) : _course = course ?? ((_) async => const ResyncResult()),
       _lecture = lecture ?? ((_) async => const ResyncResult());

  final Future<ResyncResult> Function(String) _course;
  final Future<ResyncResult> Function(String) _lecture;
  final courses = <String>[];
  final lectures = <String>[];

  @override
  bool canResync(Course course) => course.source != CourseSource.manual;

  @override
  Future<ResyncResult> resyncCourse(String courseId) {
    courses.add(courseId);
    return _course(courseId);
  }

  @override
  Future<ResyncResult> resyncLecture(String lectureId) {
    lectures.add(lectureId);
    return _lecture(lectureId);
  }
}
