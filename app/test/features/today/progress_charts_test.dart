import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/features/study_plan/data/study_plan_providers.dart';
import 'package:study_app/features/today/data/progress_stats.dart';
import 'package:study_app/features/today/widgets/progress_charts.dart';

void main() {
  late AppDatabase db;
  final today = CalendarDate(2026, 12, 6);
  final now = DateTime(2026, 12, 6, 15);

  setUp(() async {
    db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    await db
        .into(db.studyPlans)
        .insert(
          StudyPlansCompanion.insert(
            id: 'p1',
            courseId: 'c1',
            hoursPerDay: '{}',
            startDate: '2026-12-01',
            fits: true,
            requiredHoursPerDay: 1,
            generatedAt: DateTime.utc(2026, 12, 1),
          ),
        );
  });
  tearDown(() => db.close());

  Future<void> task(
    String id,
    CalendarDate date,
    int minutes, {
    DateTime? doneAt,
    int? actual,
    String plan = 'p1',
  }) => db
      .into(db.studyTasks)
      .insert(
        StudyTasksCompanion.insert(
          id: id,
          planId: plan,
          date: '$date',
          phase: 'learn',
          type: 'read',
          estimatedMinutes: minutes,
          doneAt: Value(doneAt),
          actualMinutes: Value(actual),
        ),
      );

  test('today: planned and done minutes; week: minutes per done day', () async {
    await task('a', today, 30, doneAt: now);
    await task('b', today, 45);
    await task(
      'c',
      today.addDays(-2),
      20,
      doneAt: DateTime(2026, 12, 4, 9),
      actual: 25,
    );
    // Older than 7 days: left out.
    await task('d', today.addDays(-9), 60, doneAt: DateTime(2026, 11, 27));

    final s = await readProgressStats(db, today);
    expect(s.plannedToday, 75);
    expect(s.doneToday, 30);
    expect(s.days, hasLength(7));
    expect(s.days.first.date, today.addDays(-6));
    expect(s.days.last.minutes, 30);
    expect(s.days[4].minutes, 25, reason: 'measured minutes win');
    expect(s.weekMinutes, 55);
  });

  test('deleted tasks do not count', () async {
    await task('a', today, 30, doneAt: now);
    await (db.update(db.studyTasks)..where((t) => t.id.equals('a'))).write(
      StudyTasksCompanion(deletedAt: Value(now)),
    );
    final s = await readProgressStats(db, today);
    expect(s.plannedToday, 0);
    expect(s.weekMinutes, 0);
  });

  Future<void> pump(WidgetTester tester, {double width = 800}) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          planClockProvider.overrideWithValue(() => now),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ProgressCharts())),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }

  testWidgets('ring shows the share of today done; bars the week', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await task('a', today, 30, doneAt: now);
      await task('b', today, 30);
    });
    await pump(tester);
    expect(find.text("Today's plan"), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('Productivity'), findsOneWidget);
    expect(find.textContaining('this week'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty: no plan, nothing studied, and fits at 320 px', (
    tester,
  ) async {
    await pump(tester, width: 320);
    expect(find.text('No plan for today'), findsNothing);
    expect(find.text('Make a plan'), findsOneWidget);
    expect(find.text('Done plan tasks show up here.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
