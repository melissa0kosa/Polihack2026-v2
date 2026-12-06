import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/study_plan/data/study_plan_providers.dart';
import 'package:study_app/features/today/data/progress_stats.dart';
import 'package:study_app/features/today/widgets/today_tasks.dart';
import 'package:study_app/features/today/widgets/week_stats.dart';
import 'package:study_app/features/today/widgets/empty_hint.dart';

final today = CalendarDate(2026, 12, 6);

ProgressStats week(List<int> minutes) => ProgressStats(
  plannedToday: 60,
  doneToday: 0,
  days: [
    for (var i = 0; i < 7; i++)
      (date: today.addDays(i - 6), minutes: minutes[i]),
  ],
);

void main() {
  group('weekFigures', () {
    test('streak counts back from today, best day, days studied', () {
      final f = weekFigures(week([30, 0, 20, 40, 90, 10, 25]));
      expect(f.streak, 5);
      expect(f.best!.minutes, 90);
      expect(f.best!.date, today.addDays(-2));
      expect(f.studied, 6);
      expect(f.week, 215);
    });

    test('nothing yet today does not break the streak', () {
      expect(weekFigures(week([0, 0, 0, 0, 10, 20, 0])).streak, 2);
    });

    test('an empty week', () {
      final f = weekFigures(week([0, 0, 0, 0, 0, 0, 0]));
      expect((f.streak, f.best, f.studied), (0, null, 0));
    });
  });

  testWidgets('stats tiles show the figures', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          progressStatsProvider.overrideWithValue(
            AsyncData(week([30, 0, 20, 40, 90, 10, 25])),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: WeekStats()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('3 h 35 min'), findsOneWidget);
    expect(find.text('5 days'), findsOneWidget);
    expect(find.text(_weekday(today.addDays(-2))), findsOneWidget);
    expect(find.text('6 of 7'), findsOneWidget);
  });

  testWidgets('an empty week shows one hint, not tiles of zeros', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          progressStatsProvider.overrideWithValue(
            AsyncData(week([0, 0, 0, 0, 0, 0, 0])),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: WeekStats()),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(EmptyHint), findsOneWidget);
    expect(find.text('Review flashcards'), findsOneWidget);
    expect(find.text('0 min'), findsNothing);
    expect(find.text('0 days'), findsNothing);
    expect(find.text('–'), findsNothing);
  });

  for (final width in [320.0, 800.0]) {
    testWidgets('EmptyHint fits at $width px', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: EmptyHint(
                  icon: Icons.event_available_outlined,
                  message:
                      'Nothing planned today. A plan spreads your lectures '
                      'over the days before the exam.',
                  action: 'Make a plan',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Make a plan'), findsOneWidget);
    });
  }

  group('TodayTasks', () {
    Future<void> pump(WidgetTester tester, List<StudyTaskView> tasks) async {
      final plan = StudyPlanView(
        id: 'p',
        courseId: 'c',
        hoursPerDay: const WeeklyHours.everyDay(2),
        startDate: today,
        fits: true,
        requiredHoursPerDay: 1,
        generatedAt: DateTime(2026),
        tasks: tasks,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            coursesRepositoryProvider.overrideWithValue(
              InMemoryCoursesRepository(
                courses: const [Course(id: 'c', name: 'Algorithms')],
              ),
            ),
            studyPlanProvider('c').overrideWith((ref) => Stream.value(plan)),
            planClockProvider.overrideWithValue(() => DateTime(2026, 12, 6, 9)),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: const Scaffold(
              body: SingleChildScrollView(child: TodayTasks()),
            ),
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    StudyTaskView task(String id, {int minutes = 30, bool done = false}) =>
        StudyTaskView(
          id: id,
          date: today,
          phase: 'learn',
          type: 'learn',
          estimatedMinutes: minutes,
          doneAt: done ? DateTime(2026, 12, 6, 8) : null,
        );

    testWidgets("lists today's tasks, open ones first, with time left", (
      tester,
    ) async {
      await pump(tester, [
        task('a', done: true),
        task('b', minutes: 45),
        task('c', minutes: 15),
      ]);
      expect(find.text('2 left · 1 h'), findsOneWidget);
      double top(String id) => tester.getTopLeft(find.byKey(ValueKey(id))).dy;
      expect(top('a'), greaterThan(top('b')), reason: 'done tasks last');
      expect(top('a'), greaterThan(top('c')));
    });

    testWidgets('caps the list and points to the plan', (tester) async {
      await pump(tester, [for (var i = 0; i < 7; i++) task('t$i')]);
      expect(find.text('2 more in your study plan'), findsOneWidget);
    });

    testWidgets('nothing planned offers to make a plan', (tester) async {
      await pump(tester, const []);
      expect(find.textContaining('Nothing planned today.'), findsOneWidget);
      expect(find.text('Make a plan'), findsOneWidget);
    });
  });
}

String _weekday(CalendarDate d) => const [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
][d.weekday - 1];
