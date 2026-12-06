import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/features/study_plan/data/study_plan_providers.dart';
import 'package:study_app/features/today/data/upcoming_exams.dart';
import 'package:study_app/features/today/widgets/exam_countdown.dart';

void main() {
  late AppDatabase db;
  final today = CalendarDate(2026, 12, 6);
  final now = DateTime(2026, 12, 6, 15);

  setUp(() {
    db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
  });
  tearDown(() => db.close());

  Future<void> exam(
    String course,
    String? date, {
    String? plan,
    bool deletedPlan = false,
    bool deletedCourse = false,
  }) async {
    await db
        .into(db.courses)
        .insertOnConflictUpdate(
          CoursesCompanion.insert(
            id: course,
            name: 'Course $course',
            source: 'manual',
            deletedAt: Value(deletedCourse ? now : null),
          ),
        );
    await db
        .into(db.studyPlans)
        .insert(
          StudyPlansCompanion.insert(
            id: plan ?? 'p-$course',
            courseId: course,
            goal: Value(date == null ? 'keep_up' : 'exam'),
            examDate: Value(date),
            hoursPerDay: '{}',
            startDate: '2026-12-01',
            fits: true,
            requiredHoursPerDay: 1,
            generatedAt: DateTime.utc(2026, 12, 1),
            deletedAt: Value(deletedPlan ? now : null),
          ),
        );
  }

  test(
    'soonest first, from today on; past, deleted and goal-less skipped',
    () async {
      await exam('a', '2026-12-20');
      await exam('b', '2026-12-06');
      await exam('c', '2026-12-07');
      await exam('past', '2026-12-05');
      await exam('none', null);
      await exam('gone', '2026-12-10', deletedPlan: true);
      await exam('dropped', '2026-12-10', deletedCourse: true);

      final list = await readUpcomingExams(db, today);
      expect([for (final e in list) e.courseId], ['b', 'c', 'a']);
      expect([for (final e in list) e.daysLeft], [0, 1, 14]);
    },
  );

  test('one card per course: its soonest exam', () async {
    await exam('a', '2027-01-20', plan: 'p1');
    await exam('a', '2026-12-16', plan: 'p2');
    final list = await readUpcomingExams(db, today);
    expect(list, hasLength(1));
    expect(list.single.daysLeft, 10);
  });

  test('countdown wording', () {
    expect(countdownLabel(0), (figure: 'Today', unit: ''));
    expect(countdownLabel(1), (figure: '1', unit: 'day'));
    expect(countdownLabel(12), (figure: '12', unit: 'days'));
  });

  Future<GoRouter> pump(WidgetTester tester, {double width = 800}) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(
            body: SingleChildScrollView(child: ExamCountdown()),
          ),
        ),
        GoRoute(path: '/plan', builder: (_, _) => const Text('Plan page')),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          planClockProvider.overrideWithValue(() => now),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    return router;
  }

  testWidgets('no exams: nothing shown', (tester) async {
    await pump(tester);
    expect(find.text('Upcoming exams'), findsNothing);
  });

  testWidgets('cards count down; tapping opens that course\'s plan', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await exam('a', '2026-12-18');
      await exam('b', '2026-12-06');
    });
    await pump(tester);
    expect(find.text('Upcoming exams'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('days'), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ExamCountdown)),
    );
    await tester.tap(find.text('Course a'));
    await tester.pumpAndSettle();
    expect(find.text('Plan page'), findsOneWidget);
    expect(container.read(selectedPlanCourseProvider), 'a');
  });

  testWidgets('more than 4: the rest counted; fits at 320 px', (tester) async {
    await tester.runAsync(() async {
      for (var i = 0; i < 6; i++) {
        await exam('c$i', '2026-12-${10 + i}');
      }
    });
    await pump(tester, width: 320);
    expect(find.text('2 more exams'), findsOneWidget);
    expect(find.text('Course c5'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
