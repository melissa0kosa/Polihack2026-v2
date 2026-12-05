import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/onboarding/subject_matcher.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/onboarding/data/course_setup.dart';
import 'package:study_app/features/onboarding/data/onboarding_providers.dart';
import 'package:study_app/features/sources/data/folder_picker.dart';
import 'package:study_app/features/sources/data/folder_survey.dart';
import 'package:study_app/features/sources/data/moodle_auth.dart';
import 'package:study_app/features/sources/data/sources_providers.dart';
import 'package:study_app/features/sources/data/watched_folders.dart';
import 'package:study_app/features/study_plan/data/study_plan_providers.dart';

final now = DateTime(2026, 12, 7, 10);

class FakeSetup implements CourseSetup {
  List<CourseMatch> matches = const [];
  final searches = <String>[];
  final started = <MatchCandidate>[];
  final folders = <String>[];
  Object? startError;
  Object? folderError;

  @override
  Future<List<CourseMatch>> find(String subject) async {
    searches.add(subject);
    return matches;
  }

  @override
  Future<String> start(MatchCandidate match) async {
    if (startError case final e?) throw e;
    started.add(match);
    return 'c';
  }

  @override
  Future<String> startFolder(String path) async {
    folders.add(path);
    if (folderError case final e?) throw e;
    return 'c';
  }
}

class FakePicker implements FolderPicker {
  String? result;

  @override
  Future<String?> pickFolder() async => result;
}

Lecture lecture(String id, LectureStatus status) => Lecture(
  id: id,
  courseId: 'c',
  sourceFileId: 'f-$id',
  title: '$id.pdf',
  orderIndex: 0,
  status: status,
  outputLanguage: 'en',
);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> drain(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late AppDatabase db;
  late InMemoryCoursesRepository courses;
  late FakeSetup setup;
  late FakePicker picker;
  late FakeMoodleAuthService moodle;
  late InMemoryWatchedFoldersService folders;
  // Still scanning, unless a test says otherwise.
  Future<FolderSurvey> Function(String) surveyor = (_) =>
      Completer<FolderSurvey>().future;

  setUp(() {
    db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    courses = InMemoryCoursesRepository(
      courses: const [Course(id: 'c', name: 'Algorithms')],
      lectures: [
        lecture('heaps', LectureStatus.ready),
        lecture('graphs', LectureStatus.processing),
      ],
    );
    setup = FakeSetup()
      ..matches = const [
        CourseMatch(
          MatchCandidate(
            source: MatchSource.moodle,
            name: 'Algorithms',
            courseId: 'c',
            code: 'ALG-101',
            lectureCount: 12,
          ),
          0.9,
        ),
        CourseMatch(
          MatchCandidate(
            source: MatchSource.syncedFolder,
            name: 'Algorithms Lectures',
            path: r'C:\Teams\Algorithms - Documents\Lectures',
          ),
          0.7,
        ),
      ];
    picker = FakePicker();
    moodle = FakeMoodleAuthService(delay: Duration.zero);
    folders = InMemoryWatchedFoldersService();
  });
  tearDown(() async {
    await courses.dispose();
    await moodle.dispose();
    await folders.dispose();
    await db.close();
  });

  Future<void> pumpAt(
    WidgetTester tester,
    String location, {
    Size size = const Size(1200, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          studyPlanRepositoryProvider.overrideWithValue(
            StudyPlanRepository(db, clock: () => now, random: Random(1)),
          ),
          planClockProvider.overrideWithValue(() => now),
          coursesRepositoryProvider.overrideWithValue(courses),
          courseSetupProvider.overrideWithValue(setup),
          folderPickerProvider.overrideWithValue(picker),
          moodleAuthServiceProvider.overrideWithValue(moodle),
          watchedFoldersServiceProvider.overrideWithValue(folders),
          folderSurveyorProvider.overrideWithValue((p) => surveyor(p)),
        ],
        child: StudyApp(initialLocation: location),
      ),
    );
    await settle(tester);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    final finder = find.text(text).last;
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await settle(tester); // Past the search delay.
  }

  Future<void> tapAdd(WidgetTester tester, {int at = 0}) async {
    final add = find.widgetWithText(FilledButton, 'Add').at(at);
    await tester.ensureVisible(add);
    await tester.tap(add);
    await settle(tester);
  }

  testWidgets('type → results appear → add → exam plan → processing', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/start');
    expect(find.text('What do you want to learn?'), findsOneWidget);
    expect(find.text('ALREADY ADDED'), findsOneWidget);

    await search(tester, 'algo');
    expect(setup.searches, ['algo']);
    expect(find.text('2 MATCHES FOR “ALGO”'), findsOneWidget);
    expect(find.text('Best match'), findsOneWidget);
    expect(find.text('Moodle · ALG-101 · 12 lectures'), findsOneWidget);
    expect(find.text('Teams / OneDrive folder, not added yet'), findsOneWidget);

    await tapAdd(tester, at: 1);
    expect(setup.started.single.source, MatchSource.syncedFolder);

    expect(
      find.text('Algorithms Lectures added to your courses'),
      findsOneWidget,
    );
    expect(find.text('What’s your goal?'), findsOneWidget);
    for (final goal in ['Exam coming up', 'Catch up', 'Keep up', 'Revise']) {
      expect(find.text(goal), findsOneWidget);
    }

    await tapText(tester, 'Choose exam date');
    await tester.tap(find.text('21'));
    await tester.tap(find.text('OK'));
    await settle(tester);
    await tapText(tester, 'Create plan');
    await drain(tester);

    expect(find.text('Processing 2 lectures… 1 ready'), findsOneWidget);
    expect(find.text('heaps.pdf'), findsOneWidget);

    await tapText(tester, 'Open my plan');
    expect(find.text('Exam Mon 21 Dec · in 14 days'), findsOneWidget);
  });

  testWidgets('typing fast searches once; clearing shows your courses', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/start');
    await tester.enterText(find.byType(TextField), 'al');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'alg');
    await tester.pump(const Duration(milliseconds: 100));
    await search(tester, 'algo');
    expect(setup.searches, ['algo']);

    await tester.tap(find.byTooltip('Clear'));
    await settle(tester);
    expect(find.text('ALREADY ADDED'), findsOneWidget);
    expect(find.textContaining('MATCHES FOR'), findsNothing);
  });

  testWidgets('a course you already have opens directly', (tester) async {
    await pumpAt(tester, '/courses/start');
    await tapText(tester, 'Open');
    expect(setup.searches, isEmpty);
    expect(find.text('heaps.pdf'), findsOneWidget);
  });

  testWidgets('nothing found: connect Moodle or choose a folder', (
    tester,
  ) async {
    setup.matches = const [];
    picker.result = r'C:\Uni\Algebra';
    await pumpAt(tester, '/courses/start');
    await search(tester, 'algebra');
    expect(find.text('Nothing found for “algebra”'), findsOneWidget);
    expect(find.text('Connect Moodle'), findsOneWidget);

    await tapText(tester, 'Choose a folder');
    expect(setup.folders, [r'C:\Uni\Algebra']);
    expect(find.text('Algebra added to your courses'), findsOneWidget);
  });

  testWidgets('Moodle connected: no Connect button', (tester) async {
    await tester.runAsync(
      () => moodle.signIn(
        siteUrl: 'https://moodle.uni.edu',
        username: 'demo',
        password: 'demo',
      ),
    );
    setup.matches = const [];
    await pumpAt(tester, '/courses/start');
    await search(tester, 'algebra');
    expect(find.text('Connect Moodle'), findsNothing);
    expect(find.text('Choose a folder'), findsOneWidget);
  });

  testWidgets('a folder that cannot be added explains why', (tester) async {
    setup.startError = const FolderException(FolderErrorCode.insideWatched);
    await pumpAt(tester, '/courses/start');
    await search(tester, 'algo');
    await tapAdd(tester);
    expect(
      find.text(const FolderException(FolderErrorCode.insideWatched).message),
      findsOneWidget,
    );
    expect(find.text('2 MATCHES FOR “ALGO”'), findsOneWidget);
  });

  testWidgets('a folder of synced Teams says it became several courses', (
    tester,
  ) async {
    setup.folderError = const FolderSplitException(3);
    picker.result = r'C:\Teams';
    await pumpAt(tester, '/courses/start');
    await search(tester, 'algo');
    final searches = setup.searches.length;
    await tester.tap(find.text('Choose a folder'));
    await settle(tester);

    expect(setup.folders, [r'C:\Teams']);
    expect(find.text(const FolderSplitException(3).message), findsOneWidget);
    expect(find.text('What do you want to learn?'), findsOneWidget);
    expect(setup.searches.length, searches + 1, reason: 'searched again');
  });

  testWidgets('skip the plan; no lectures yet', (tester) async {
    await courses.dispose();
    courses = InMemoryCoursesRepository(
      courses: const [Course(id: 'c', name: 'Algorithms')],
    );
    await pumpAt(tester, '/courses/start');
    await search(tester, 'algo');
    await tapAdd(tester);
    await tapText(tester, 'Skip, plan later');
    expect(find.text('Looking for lectures…'), findsOneWidget);
  });

  group('folder course with no lectures yet (#178)', () {
    setUp(() async {
      await courses.dispose();
      courses = InMemoryCoursesRepository(
        courses: const [Course(id: 'c', name: 'Algorithms Lectures')],
      );
    });
    tearDown(() => surveyor = (_) => Completer<FolderSurvey>().future);

    testWidgets('an empty folder says so and offers another', (tester) async {
      final surveyed = <String>[];
      surveyor = (path) async {
        surveyed.add(path);
        return const FolderSurvey(others: {'zip': 1});
      };
      await pumpAt(tester, '/courses/start');
      await search(tester, 'algo');
      await tapAdd(tester, at: 1);
      await tapText(tester, 'Skip, plan later');

      expect(surveyed, [r'C:\Teams\Algorithms - Documents\Lectures']);
      expect(find.text('No lectures found in this folder'), findsOneWidget);
      expect(find.textContaining('This folder has: 1 .zip.'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      picker.result = r'C:\Teams\Algorithms - Documents\Slides';
      await tapText(tester, 'Choose another folder');
      expect(setup.folders.last, r'C:\Teams\Algorithms - Documents\Slides');
    });

    testWidgets('lecture files found: says how many', (tester) async {
      surveyor = (_) async => const FolderSurvey(lectures: 9);
      await pumpAt(tester, '/courses/start');
      await search(tester, 'algo');
      await tapAdd(tester, at: 1);
      await tapText(tester, 'Skip, plan later');
      expect(
        find.text('Found 9 lectures in Algorithms Lectures'),
        findsOneWidget,
      );
    });

    testWidgets('still scanning: keeps looking', (tester) async {
      await pumpAt(tester, '/courses/start');
      await search(tester, 'algo');
      await tapAdd(tester, at: 1);
      await tapText(tester, 'Skip, plan later');
      expect(find.text('Looking for lectures…'), findsOneWidget);
    });
  });

  testWidgets('Courses screen button opens onboarding', (tester) async {
    await pumpAt(tester, '/courses');
    await tapText(tester, 'Start learning a subject');
    expect(find.text('What do you want to learn?'), findsOneWidget);
  });

  testWidgets('small window has no overflow', (tester) async {
    await pumpAt(tester, '/courses/start', size: const Size(360, 700));
    expect(tester.takeException(), isNull);
    await search(tester, 'algo');
    expect(tester.takeException(), isNull);
    await tapAdd(tester);
    expect(tester.takeException(), isNull);
  });
}
