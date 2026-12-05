import 'dart:async';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/moodle/moodle_sync.dart';
import 'package:study_app/features/courses/data/course_resync.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/sources/data/moodle_auth.dart';

const folderCourse = Course(
  id: 'f',
  name: 'Algorithms',
  source: CourseSource.folder,
  folderPath: r'C:\Teams\Algorithms',
);
const moodleCourse = Course(
  id: 'm',
  name: 'Linear Algebra',
  source: CourseSource.moodle,
);
const manualCourse = Course(id: 'x', name: 'Notes');

void main() {
  group('AppCourseResync', () {
    late Map<String, int> lectures;
    late List<String> calls;
    late bool folderThere;
    late bool signedIn;
    late MoodleSyncResult moodleResult;

    AppCourseResync resync() => AppCourseResync(
      countLectures: (id) async => lectures[id] ?? 0,
      scanFolder: (id) async {
        calls.add('scan $id');
        lectures[id] = (lectures[id] ?? 0) + 3;
        return 3;
      },
      folderExists: (_) => folderThere,
      moodleSignedIn: () async => signedIn,
      syncMoodle: () async {
        calls.add('moodle');
        lectures['m'] = (lectures['m'] ?? 0) + 1;
        // New files in other Moodle courses don't count for this one.
        lectures['other'] = (lectures['other'] ?? 0) + 5;
        return moodleResult;
      },
      syncCloud: () async => calls.add('cloud'),
    );

    setUp(() {
      lectures = {'f': 2, 'm': 4};
      calls = [];
      folderThere = true;
      signedIn = true;
      moodleResult = const MoodleSyncResult(courses: 2, newLectures: 6);
    });

    test('folder course: rescan, then sync', () async {
      final r = await resync().resync(folderCourse);
      expect(calls, ['scan f', 'cloud']);
      expect(r.message, '3 new lectures found.');
    });

    test('folder missing or not on this PC', () async {
      folderThere = false;
      expect(
        (await resync().resync(folderCourse)).message,
        r'Folder not found: C:\Teams\Algorithms',
      );
      final unlinked = await resync().resync(
        const Course(id: 'f', name: 'A', source: CourseSource.folder),
      );
      expect(unlinked.message, contains('no folder on this PC'));
      expect(calls, isEmpty);
    });

    test('Moodle course counts only its own new lectures', () async {
      final r = await resync().resync(moodleCourse);
      expect(calls, ['moodle', 'cloud']);
      expect(r.message, '1 new lecture found.');
    });

    test('Moodle signed out or failing', () async {
      signedIn = false;
      expect(
        (await resync().resync(moodleCourse)).message,
        'Moodle: sign in again in Sources.',
      );
      signedIn = true;
      moodleResult = const MoodleSyncResult(error: MoodleErrorCode.network);
      expect(
        (await resync().resync(moodleCourse)).message,
        'Moodle: No connection. Check your internet and try again.',
      );
      expect(calls, ['moodle']);
    });

    test('nothing new is up to date', () async {
      final r = AppCourseResync(
        countLectures: (_) async => 7,
        scanFolder: (_) async => 0,
        folderExists: (_) => true,
        moodleSignedIn: () async => true,
        syncMoodle: () async => const MoodleSyncResult(),
        syncCloud: () async {},
      );
      expect((await r.resync(folderCourse)).message, 'Up to date.');
    });

    test('only folder and Moodle courses can resync', () {
      expect(resync().canResync(folderCourse), isTrue);
      expect(resync().canResync(moodleCourse), isTrue);
      expect(resync().canResync(manualCourse), isFalse);
    });
  });

  group('Resync button', () {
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

    testWidgets('runs, shows progress, then the result', (tester) async {
      final done = Completer<ResyncResult>();
      final fake = _FakeResync((_) => done.future);
      await pumpAt(tester, '/courses/f', fake);

      await tester.tap(find.text('Resync'));
      await tester.pump();
      expect(find.text('Checking…'), findsOneWidget);
      // Disabled while running: a second tap does nothing.
      await tester.tap(find.text('Checking…'));
      await tester.pump();
      expect(fake.runs, 1);

      done.complete(const ResyncResult(newLectures: 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('2 new lectures found.'), findsOneWidget);
      expect(find.text('Resync'), findsOneWidget);
    });

    testWidgets('a problem is shown as it is', (tester) async {
      await pumpAt(
        tester,
        '/courses/f',
        _FakeResync(
          (_) async => const ResyncResult(problem: 'Folder not found: X'),
        ),
      );
      await tester.tap(find.text('Resync'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Folder not found: X'), findsOneWidget);
    });

    testWidgets('an unexpected error says so', (tester) async {
      await pumpAt(
        tester,
        '/courses/f',
        _FakeResync((_) async => throw StateError('db')),
      );
      await tester.tap(find.text('Resync'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.text('Could not check for new files. Try again.'),
        findsOneWidget,
      );
    });

    testWidgets('hidden for a course without a source', (tester) async {
      await pumpAt(
        tester,
        '/courses/x',
        _FakeResync((_) async => const ResyncResult()),
      );
      expect(find.text('Resync'), findsNothing);
    });

    testWidgets('hidden in demo mode (no resync)', (tester) async {
      await pumpAt(tester, '/courses/f', null);
      expect(find.text('Resync'), findsNothing);
    });
  });
}

class _FakeResync implements CourseResync {
  _FakeResync(this._run);

  final Future<ResyncResult> Function(Course) _run;
  int runs = 0;

  @override
  bool canResync(Course course) => course.source != CourseSource.manual;

  @override
  Future<ResyncResult> resync(Course course) {
    runs++;
    return _run(course);
  }
}
