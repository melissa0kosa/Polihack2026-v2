import 'dart:math';

import 'package:drift/drift.dart' show DatabaseConnection, Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/study_plan/data/study_plan_providers.dart';

/// Monday 7 December 2026, 10:00 local.
final now = DateTime(2026, 12, 7, 10);

Lecture lecture(String id, String title, int order, int minutes) => Lecture(
  id: id,
  courseId: 'c',
  sourceFileId: 'f-$id',
  title: title,
  orderIndex: order,
  status: LectureStatus.ready,
  outputLanguage: 'en',
  estimatedMinutes: minutes,
);

/// Lets database work started from the UI finish: it needs real time
/// between frames.
Future<void> drain(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late AppDatabase db;
  late StudyPlanRepository plans;
  late InMemoryCoursesRepository courses;
  final lectures = [
    lecture('l1', 'Heaps.pdf', 0, 60),
    lecture('l2', 'Sorting.pdf', 1, 40),
  ];

  setUp(() {
    db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    plans = StudyPlanRepository(db, clock: () => now, random: Random(1));
    courses = InMemoryCoursesRepository(
      courses: const [
        Course(id: 'c', name: 'Algorithms'),
        Course(id: 'c2', name: 'Linear Algebra'),
      ],
      lectures: lectures,
    );
  });
  tearDown(() async {
    await courses.dispose();
    await db.close();
  });

  Future<void> addLecturesToDb(WidgetTester tester) =>
      tester.runAsync(() async {
        for (final l in lectures) {
          await db
              .into(db.lectures)
              .insert(
                LecturesCompanion.insert(
                  id: l.id,
                  courseId: l.courseId,
                  sourceFileId: l.sourceFileId,
                  title: l.title,
                  outputLanguage: 'en',
                  orderIndex: Value(l.orderIndex),
                  status: const Value('ready'),
                  estimatedMinutes: Value(l.estimatedMinutes),
                ),
              );
        }
      });

  Future<void> pumpPlan(
    WidgetTester tester, {
    Size size = const Size(1200, 1600),
    InMemoryCoursesRepository? courseRepository,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          studyPlanRepositoryProvider.overrideWithValue(plans),
          coursesRepositoryProvider.overrideWithValue(
            courseRepository ?? courses,
          ),
          planClockProvider.overrideWithValue(() => now),
          // These tests are about one course's plan, not all courses.
          selectedPlanCourseProvider.overrideWith(_Algorithms.new),
        ],
        child: const StudyApp(initialLocation: '/plan'),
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

  Future<void> createPlan(
    WidgetTester tester,
    String goal, {
    String? day,
  }) async {
    await addLecturesToDb(tester);
    await pumpPlan(tester);
    await tapText(tester, goal);
    if (day != null) {
      await tapText(
        tester,
        goal == 'Exam coming up' ? 'Choose exam date' : 'Choose a date',
      );
      await tester.tap(find.text(day));
      await tester.tap(find.text('OK'));
      await settle(tester);
    }
    await tapText(tester, 'Create plan');
    await drain(tester);
  }

  Future<StudyPlanView> saved(WidgetTester tester) async =>
      (await tester.runAsync(() => plans.watchPlan('c', anyGoal: true).first))!;

  testWidgets('catch up by a date', (tester) async {
    await createPlan(tester, 'Catch up', day: '18');
    expect(find.text('Catching up · by Fri 18 Dec'), findsOneWidget);
    expect(find.text('Learn Heaps.pdf'), findsWidgets);
    final plan = await saved(tester);
    expect(plan.goal, PlanGoal.catchUp);
    expect(plan.targetDate, CalendarDate(2026, 12, 18));
    expect(plan.examDateOrNull, isNull);
  });

  testWidgets('keep up needs no date', (tester) async {
    await addLecturesToDb(tester);
    await pumpPlan(tester);
    await tapText(tester, 'Keep up');
    expect(find.text('Choose a date'), findsNothing);
    expect(find.text('Choose exam date'), findsNothing);
    await tapText(tester, 'Create plan');
    await drain(tester);
    expect(find.text('Keeping up · 14 h a week'), findsOneWidget);
    expect((await saved(tester)).goal, PlanGoal.keepUp);
  });

  testWidgets('revise without a date is open-ended', (tester) async {
    await createPlan(tester, 'Revise');
    expect(find.text('Revising'), findsOneWidget);
    final plan = await saved(tester);
    expect(plan.goal, PlanGoal.revise);
    expect(plan.targetDate, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a picked target date can be removed again', (tester) async {
    await addLecturesToDb(tester);
    await pumpPlan(tester);
    await tapText(tester, 'Catch up');
    await tapText(tester, 'Choose a date');
    await tester.tap(find.text('18'));
    await tester.tap(find.text('OK'));
    await settle(tester);
    await tester.tap(find.byTooltip('No date'));
    await settle(tester);
    expect(find.text('Choose a date'), findsOneWidget);
    await tapText(tester, 'Create plan');
    await drain(tester);
    expect(find.text('Catching up'), findsOneWidget);
  });

  testWidgets('the exam goal still needs its date', (tester) async {
    await addLecturesToDb(tester);
    await pumpPlan(tester);
    await tapText(tester, 'Create plan');
    expect(find.text('Pick the exam date.'), findsOneWidget);
    // Switching goal clears the message.
    await tapText(tester, 'Keep up');
    expect(find.text('Pick the exam date.'), findsNothing);
  });

  testWidgets('an exam plan can change to another goal', (tester) async {
    await createPlan(tester, 'Exam coming up', day: '21');
    expect(find.text('Exam Mon 21 Dec · in 14 days'), findsOneWidget);
    await tapText(tester, 'Edit');
    await tapText(tester, 'Keep up');
    await tapText(tester, 'Update plan');
    await drain(tester);
    expect(find.text('Keeping up · 14 h a week'), findsOneWidget);
    final plan = await saved(tester);
    expect(plan.goal, PlanGoal.keepUp);
    expect(plan.examDateOrNull, isNull);
  });

  testWidgets('a target date in the past says so', (tester) async {
    await addLecturesToDb(tester);
    await tester.runAsync(
      () => plans.savePlan(
        courseId: 'c',
        goal: PlanGoal.catchUp,
        targetDate: CalendarDate(2026, 12, 9),
        hoursPerDay: const WeeklyHours.everyDay(2),
      ),
    );
    // Three days later.
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          studyPlanRepositoryProvider.overrideWithValue(plans),
          coursesRepositoryProvider.overrideWithValue(courses),
          planClockProvider.overrideWithValue(
            () => now.add(const Duration(days: 3)),
          ),
          selectedPlanCourseProvider.overrideWith(_Algorithms.new),
        ],
        child: const StudyApp(initialLocation: '/plan'),
      ),
    );
    await drain(tester);
    expect(find.textContaining('The date you set has passed'), findsOneWidget);
  });

  testWidgets('goal cards fit a small window', (tester) async {
    await addLecturesToDb(tester);
    await pumpPlan(tester, size: const Size(360, 900));
    await tapText(tester, 'Revise');
    expect(tester.takeException(), isNull);
  });
}

class _Algorithms extends SelectedPlanCourse {
  @override
  String? build() => 'c';
}
