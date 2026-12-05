import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/watcher/upload_queue.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/courses/data/processing_status.dart';

/// Monday 7 December 2026, 10:00 local.
final now = DateTime(2026, 12, 7, 10);

QueuePause daily(DateTime until) =>
    QueuePause(until: until, reason: QuotaError.daily);

class FakeActions implements LectureActions {
  final retried = <String>[];
  final retriedCourses = <String>[];
  final prioritized = <String>[];
  bool result = true;
  int failedCount = 2;
  Object? error;

  @override
  Future<bool> retry(String lectureId) async {
    if (error case final e?) throw e;
    retried.add(lectureId);
    return result;
  }

  @override
  Future<int> retryFailed(String courseId) async {
    if (error case final e?) throw e;
    retriedCourses.add(courseId);
    return failedCount;
  }

  @override
  void prioritize(String lectureId) => prioritized.add(lectureId);
}

Lecture lecture(
  String id,
  LectureStatus status, {
  String? error,
  int order = 0,
}) => Lecture(
  id: id,
  courseId: 'c',
  sourceFileId: 'f-$id',
  title: '$id.pdf',
  orderIndex: order,
  status: status,
  outputLanguage: 'en',
  errorCode: error,
);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('texts', () {
    test('resume time: today, tomorrow, later', () {
      expect(resumeTime(DateTime(2026, 12, 7, 13, 5), now), '13:05');
      expect(resumeTime(DateTime(2026, 12, 8, 9), now), 'tomorrow 09:00');
      expect(resumeTime(DateTime(2026, 12, 10, 9), now), 'Thu 09:00');
      // Already past (the queue clears it soon): still a time, not an error.
      expect(resumeTime(DateTime(2026, 12, 7, 9), now), '09:00');
    });

    test('resume in', () {
      expect(
        resumeIn(now.add(const Duration(seconds: 20)), now),
        'in a minute',
      );
      expect(resumeIn(now.add(const Duration(minutes: 45)), now), 'in 45 min');
      expect(resumeIn(now.add(const Duration(hours: 3)), now), 'in 3 h');
      expect(
        resumeIn(now.subtract(const Duration(minutes: 5)), now),
        'in a minute',
      );
    });

    test('banner and badge per reason', () {
      final p = daily(DateTime(2026, 12, 7, 13));
      expect(
        pauseMessage(p, now),
        'Daily AI limit reached. New lectures will be processed from 13:00 '
        '(in 3 h). Your ready lectures still work.',
      );
      expect(pauseBadge(p, now), 'Waiting: AI limit, resumes 13:00');
      final busy = QueuePause(
        until: now.add(const Duration(minutes: 2)),
        reason: QuotaError.shortTerm,
      );
      expect(pauseMessage(busy, now), startsWith('AI is busy'));
      expect(pauseBadge(busy, now), contains('few minutes'));
    });
  });

  test('reading the pause never starts the upload queue', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(lecturePauseProvider), isNull);
    expect(container.read(lectureUploadQueueProvider.exists), isFalse);
    // Prioritizing without a queue is a no-op, not a queue start.
    container.read(lectureActionsProvider).prioritize('l');
    expect(container.read(lectureUploadQueueProvider.exists), isFalse);
  });

  group('screens', () {
    late InMemoryCoursesRepository courses;
    late FakeActions actions;
    late AppDatabase db;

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
          lecture('heaps', LectureStatus.ready, order: 0),
          lecture('graphs', LectureStatus.pending, order: 1),
          lecture(
            'trees',
            LectureStatus.failed,
            error: 'quota_exceeded',
            order: 2,
          ),
          lecture(
            'sorting',
            LectureStatus.failed,
            error: 'extraction_failed',
            order: 3,
          ),
        ],
      );
      actions = FakeActions();
    });
    tearDown(() async {
      await courses.dispose();
      await db.close();
    });

    Future<void> pumpAt(
      WidgetTester tester,
      String location, {
      QueuePause? pause,
      Size size = const Size(1200, 900),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            coursesRepositoryProvider.overrideWithValue(courses),
            lecturePauseProvider.overrideWithValue(pause),
            pauseClockProvider.overrideWithValue(() => now),
            lectureActionsProvider.overrideWithValue(actions),
          ],
          child: StudyApp(initialLocation: location),
        ),
      );
      await settle(tester);
    }

    const banner =
        'Daily AI limit reached. New lectures will be processed from 13:00 '
        '(in 3 h). Your ready lectures still work.';

    testWidgets('no pause, no banner', (tester) async {
      await pumpAt(tester, '/courses/c');
      expect(find.byKey(const ValueKey('processing-pause')), findsNothing);
      expect(find.text('Not uploaded yet'), findsOneWidget);
    });

    testWidgets('Courses show the pause', (tester) async {
      await pumpAt(tester, '/courses', pause: daily(DateTime(2026, 12, 7, 13)));
      expect(find.text(banner), findsOneWidget);
    });

    testWidgets('the course page shows the pause', (tester) async {
      final pause = daily(DateTime(2026, 12, 7, 13));
      await pumpAt(tester, '/courses/c', pause: pause);
      expect(find.text(banner), findsOneWidget);
      // Waiting lectures say why; ready and failed ones keep their status.
      expect(find.text('Waiting: AI limit, resumes 13:00'), findsOneWidget);
      expect(find.textContaining('Ready'), findsOneWidget);
      expect(find.text('Failed: The AI limit was reached'), findsOneWidget);
    });

    testWidgets('Retry one failed lecture', (tester) async {
      await pumpAt(tester, '/courses/c');
      expect(find.text('Retry'), findsNWidgets(2));
      await tester.tap(find.text('Retry').first);
      await settle(tester);
      expect(actions.retried, ['trees']);
      expect(find.text('Sent for processing again.'), findsOneWidget);
    });

    testWidgets('Retry when it is not failed anymore', (tester) async {
      actions.result = false;
      await pumpAt(tester, '/courses/c');
      await tester.tap(find.text('Retry').first);
      await settle(tester);
      expect(find.text('This lecture is not failed anymore.'), findsOneWidget);
    });

    testWidgets('Retry all failed lectures of the course', (tester) async {
      await pumpAt(tester, '/courses/c');
      expect(find.text('2 lectures could not be processed.'), findsOneWidget);
      await tester.tap(find.text('Retry all'));
      await settle(tester);
      expect(actions.retriedCourses, ['c']);
      expect(
        find.text('2 lectures sent for processing again.'),
        findsOneWidget,
      );
    });

    testWidgets('a failing retry says so', (tester) async {
      actions.error = StateError('db');
      await pumpAt(tester, '/courses/c');
      await tester.tap(find.text('Retry').first);
      await settle(tester);
      expect(find.text('Could not retry. Try again.'), findsOneWidget);
    });

    testWidgets('opening a waiting lecture puts it first', (tester) async {
      final pause = daily(DateTime(2026, 12, 7, 13));
      await pumpAt(tester, '/courses/c/lectures/graphs', pause: pause);
      expect(actions.prioritized, ['graphs']);
      expect(find.text('Notes are on the way'), findsOneWidget);
      expect(find.text(banner), findsOneWidget);
    });

    testWidgets('a failed lecture page can try again', (tester) async {
      await pumpAt(tester, '/courses/c/lectures/sorting');
      expect(actions.prioritized, isEmpty);
      expect(find.text('Failed: The file could not be read'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(actions.retried, ['sorting']);
      expect(actions.prioritized, ['sorting']);
    });

    testWidgets('narrow window has no overflow', (tester) async {
      await pumpAt(
        tester,
        '/courses/c',
        pause: daily(DateTime(2026, 12, 8, 9)),
        size: const Size(360, 800),
      );
      expect(tester.takeException(), isNull);
      // The toolbar actions become icons with their label as tooltip.
      expect(find.text('Course quiz'), findsNothing);
      expect(find.byTooltip('Course quiz'), findsOneWidget);
    });
  });
}
