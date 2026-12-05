import 'dart:math';

import 'package:drift/drift.dart' show DatabaseConnection, Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/db/study_preferences_repository.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/notes/lecture_notes_screen.dart';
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

  /// Picks a course (or "All courses") in the drop-down at the top.
  Future<void> pickCourse(WidgetTester tester, String name) async {
    await tester.tap(find.byKey(const ValueKey('plan-course')));
    await settle(tester);
    await tester.tap(find.text(name).last);
    await settle(tester);
  }

  testWidgets('no courses points to adding one', (tester) async {
    final empty = InMemoryCoursesRepository();
    addTearDown(empty.dispose);
    await pumpPlan(tester, courseRepository: empty);
    expect(find.text('No courses yet'), findsOneWidget);
    await tapText(tester, 'Add a course');
    expect(find.text('What do you want to learn?'), findsOneWidget);
  });

  testWidgets('create a plan: validation, date picker, then the plan', (
    tester,
  ) async {
    await addLecturesToDb(tester);
    await pumpPlan(tester);
    await pickCourse(tester, 'Algorithms');
    expect(find.text('Plan Algorithms'), findsOneWidget);
    expect(find.text('2 h'), findsOneWidget);

    await tapText(tester, 'Create plan');
    expect(find.text('Pick the exam date.'), findsOneWidget);

    // Hours down to zero: the form explains and cannot be sent.
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byTooltip('Less time on Every day'));
      await tester.pump();
    }
    expect(find.text('Add study time on at least one day.'), findsOneWidget);
    final create = find.widgetWithText(FilledButton, 'Create plan');
    expect(tester.widget<FilledButton>(create).onPressed, isNull);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('More time on Every day'));
      await tester.pump();
    }

    await tapText(tester, 'Choose exam date');
    await tester.tap(find.text('21'));
    await tester.tap(find.text('OK'));
    await settle(tester);
    expect(find.text('Mon 21 Dec · in 14 days'), findsOneWidget);

    await tapText(tester, 'Create plan');
    await drain(tester);

    expect(find.text('Exam Mon 21 Dec · in 14 days'), findsOneWidget);
    expect(find.text('1 h every day'), findsOneWidget);
    // Learned in study blocks (45 min by default, #174), so today may hold more than one.
    expect(find.text('Learn Heaps.pdf'), findsWidgets);
    expect(find.textContaining('Not enough time'), findsNothing);
    expect(find.text('Calendar'), findsOneWidget);
  });

  testWidgets('tick a task off, open it, browse the calendar', (tester) async {
    await addLecturesToDb(tester);
    await tester.runAsync(
      () => plans.savePlan(
        courseId: 'c',
        examDate: CalendarDate(2026, 12, 21),
        hoursPerDay: const WeeklyHours.everyDay(1),
      ),
    );
    await pumpPlan(tester);

    final checkbox = find.byType(Checkbox).first;
    expect(tester.widget<Checkbox>(checkbox).value, isFalse);
    await tester.tap(checkbox);
    await drain(tester);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isTrue);
    final saved = await tester.runAsync(() => plans.watchPlan('c').first);
    expect(saved!.tasksOn(CalendarDate(2026, 12, 7)).first.isDone, isTrue);

    // A later day's tasks.
    await tester.ensureVisible(find.byKey(const ValueKey('day-2026-12-20')));
    await tester.tap(find.byKey(const ValueKey('day-2026-12-20')));
    await settle(tester);
    expect(find.text('Sun 20 Dec'), findsOneWidget);
    expect(find.text('Mock exam (whole course)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('day-2026-12-21')));
    await settle(tester);
    expect(find.text('Exam day. Good luck!'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Open').first);
    await tester.tap(find.byTooltip('Open').first);
    await settle(tester);
    expect(find.byType(LectureNotesScreen), findsOneWidget);

    // Back returns to the plan, not to Courses (#240).
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(find.byType(LectureNotesScreen), findsNothing);
    expect(find.text('Exam day. Good luck!'), findsOneWidget);
  });

  testWidgets('warns when the material does not fit', (tester) async {
    await addLecturesToDb(tester);
    await tester.runAsync(
      () => plans.savePlan(
        courseId: 'c',
        examDate: CalendarDate(2026, 12, 9),
        hoursPerDay: const WeeklyHours.everyDay(0.5),
      ),
    );
    await pumpPlan(tester);
    await pickCourse(tester, 'Algorithms');
    expect(find.text('Exam Wed 9 Dec · in 2 days'), findsOneWidget);
    expect(find.textContaining('Not enough time'), findsOneWidget);
    expect(find.textContaining('You’d need about'), findsOneWidget);
  });

  testWidgets('edit keeps the date and updates the hours', (tester) async {
    await addLecturesToDb(tester);
    await tester.runAsync(
      () => plans.savePlan(
        courseId: 'c',
        examDate: CalendarDate(2026, 12, 21),
        hoursPerDay: const WeeklyHours.everyDay(1),
      ),
    );
    await pumpPlan(tester);
    await pickCourse(tester, 'Algorithms');
    await tapText(tester, 'Edit');
    expect(find.text('Mon 21 Dec · in 14 days'), findsOneWidget);
    await tester.tap(find.text('Same every day'));
    await tester.pump();
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('More time on Sat'));
      await tester.pump();
    }
    await tapText(tester, 'Update plan');
    await drain(tester);
    expect(
      find.text(
        'Mon 1 h · Tue 1 h · Wed 1 h · Thu 1 h · Fri 1 h · Sat 2 h · Sun 1 h',
      ),
      findsOneWidget,
    );
  });

  testWidgets('switching course shows its own plan', (tester) async {
    await tester.runAsync(
      () => plans.savePlan(
        courseId: 'c',
        examDate: CalendarDate(2026, 12, 21),
        hoursPerDay: const WeeklyHours.everyDay(1),
      ),
    );
    await pumpPlan(tester);
    await pickCourse(tester, 'Algorithms');
    expect(find.textContaining('Exam Mon 21 Dec'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    await pickCourse(tester, 'Linear Algebra');
    expect(find.text('Plan Linear Algebra'), findsOneWidget);
    await pickCourse(tester, 'All courses');
    expect(find.text('Exams & deadlines'), findsOneWidget);
  });

  testWidgets('all courses: one calendar, today, exams and deadlines', (
    tester,
  ) async {
    await addLecturesToDb(tester);
    await tester.runAsync(
      () => plans.savePlan(
        courseId: 'c',
        examDate: CalendarDate(2026, 12, 21),
        hoursPerDay: const WeeklyHours.everyDay(1),
      ),
    );
    await pumpPlan(tester);

    // Opens on all courses, calendar before the task lists (#245).
    expect(find.text('All courses'), findsWidgets);
    final calendar = tester.getTopLeft(find.text('Calendar'));
    final today = tester.getTopLeft(find.text('Today').last);
    expect(calendar.dy, lessThan(today.dy));

    // Today's tasks say which course they belong to.
    expect(find.textContaining('Algorithms · '), findsWidgets);
    // The exam day is on the combined calendar.
    await tester.ensureVisible(find.byKey(const ValueKey('day-2026-12-21')));
    await tester.tap(find.byKey(const ValueKey('day-2026-12-21')));
    await settle(tester);
    expect(find.text('Exam day. Good luck!'), findsOneWidget);

    // Each course's exam, or a way to plan it.
    expect(find.text('Exams & deadlines'), findsOneWidget);
    expect(find.text('Exam Mon 21 Dec · in 14 days'), findsOneWidget);
    expect(find.text('No plan yet'), findsOneWidget);
    await tapText(tester, 'Plan it');
    expect(find.text('Plan Linear Algebra'), findsOneWidget);
  });

  testWidgets('a left-out lecture can be planned anyway (#255)', (
    tester,
  ) async {
    await addLecturesToDb(tester);
    await tester.runAsync(() async {
      await plans.savePlan(
        courseId: 'c',
        examDate: CalendarDate(2026, 12, 21),
        hoursPerDay: const WeeklyHours.everyDay(1),
      );
      // As the planner's triage would write it (§2.11).
      await db.customStatement(
        "UPDATE study_plans SET adjustments = "
        "'[{\"code\":\"dropped\",\"lecture_id\":\"l2\",\"reason\":\"strong\"}]'",
      );
    });
    await pumpPlan(tester);
    await pickCourse(tester, 'Algorithms');

    expect(find.text('Left out so the rest fits'), findsOneWidget);
    await tester.ensureVisible(find.text('Plan it anyway'));
    await tester.tap(find.text('Plan it anyway'));
    await drain(tester);
    await settle(tester);

    expect(find.text('Sorting.pdf is back in the plan.'), findsOneWidget);
    final plan = (await tester.runAsync(() => plans.watchPlan('c').first))!;
    expect(plan.pinnedLectureIds, contains('l2'));
    expect(find.text('Left out so the rest fits'), findsNothing);
  });

  testWidgets('says why the plan changed (#255)', (tester) async {
    await addLecturesToDb(tester);
    await tester.runAsync(() async {
      await StudyPreferencesRepository(db)
          .save(const StudyPreferences(restDays: {DateTime.sunday}));
      await plans.savePlan(
        courseId: 'c',
        examDate: CalendarDate(2026, 12, 21),
        hoursPerDay: const WeeklyHours.everyDay(1),
      );
    });
    await pumpPlan(tester);
    await pickCourse(tester, 'Algorithms');

    expect(find.text('Why the plan changed'), findsOneWidget);
    const reason = 'Nothing on Sundays: your rest days.';
    if (find.text(reason).evaluate().isEmpty) {
      await tapText(tester, 'Why the plan changed');
    }
    expect(find.text(reason), findsOneWidget);
    // Above the calendar.
    expect(
      tester.getTopLeft(find.text('Why the plan changed')).dy,
      lessThan(tester.getTopLeft(find.text('Calendar')).dy),
    );
  });

  testWidgets('small window has no overflow', (tester) async {
    await addLecturesToDb(tester);
    await tester.runAsync(
      () => plans.savePlan(
        courseId: 'c',
        examDate: CalendarDate(2027, 2, 1),
        hoursPerDay: const WeeklyHours(mon: 2, wed: 1.5, sat: 4),
      ),
    );
    await pumpPlan(tester, size: const Size(360, 700));
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('day-2027-02-01')),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    expect(tester.takeException(), isNull);
  });
}
