import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/task_time_tracker.dart';
import 'package:study_app/features/study_plan/widgets/study_time_scope.dart';

/// Study screens measure active time for the plan (`actual_minutes`, #234).
void main() {
  late AppDatabase db;
  late DateTime now;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 7, 9);
    await db
        .into(db.studyPlans)
        .insert(
          StudyPlansCompanion.insert(
            id: 'p1',
            courseId: 'c1',
            hoursPerDay: '{}',
            startDate: '2026-12-07',
            fits: true,
            requiredHoursPerDay: 1,
            generatedAt: now,
          ),
        );
    await db
        .into(db.studyTasks)
        .insert(
          StudyTasksCompanion.insert(
            id: 't1',
            planId: 'p1',
            date: '2026-12-07',
            phase: 'learn',
            type: 'learn_lecture',
            lectureId: const Value('l1'),
            estimatedMinutes: 45,
          ),
        );
  });
  tearDown(() => db.close());

  Future<int?> actual() async => (await (db.select(
    db.studyTasks,
  )..where((t) => t.id.equals('t1'))).getSingle()).actualMinutes;

  Widget app(Widget child) => ProviderScope(
    overrides: [
      taskTimeTrackerProvider.overrideWithValue(
        TaskTimeTracker(db, clock: () => now),
      ),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );

  testWidgets('clicks, scrolls and keys count; leaving the screen saves', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        const StudyTimeScope(
          activity: StudyActivity.notes,
          courseId: 'c1',
          lectureId: 'l1',
          child: SizedBox.expand(child: Text('Notes')),
        ),
      ),
    );
    now = now.add(const Duration(minutes: 2));
    await tester.tap(find.text('Notes'));
    now = now.add(const Duration(minutes: 2));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    now = now.add(const Duration(minutes: 1));
    final center = tester.getCenter(find.text('Notes'));
    await tester.sendEventToBinding(
      PointerScrollEvent(position: center, scrollDelta: const Offset(0, 40)),
    );
    now = now.add(const Duration(minutes: 20)); // away: does not count
    await tester.tap(find.text('Notes'));

    await tester.pumpWidget(app(const Text('Elsewhere')));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await actual(), 5);
    });
  });

  testWidgets('going to the background stops the timer', (tester) async {
    await tester.pumpWidget(
      app(
        const StudyTimeScope(
          activity: StudyActivity.notes,
          courseId: 'c1',
          lectureId: 'l1',
          child: SizedBox.expand(child: Text('Notes')),
        ),
      ),
    );
    now = now.add(const Duration(minutes: 3));
    await tester.tap(find.text('Notes'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await actual(), 3);
    });
    now = now.add(const Duration(hours: 1)); // in the background
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    now = now.add(const Duration(minutes: 2));
    await tester.pumpWidget(app(const Text('Elsewhere')));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await actual(), 5);
    });
  });
}
