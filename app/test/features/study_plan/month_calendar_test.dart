import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/features/study_plan/widgets/month_calendar.dart';
import 'package:study_app/features/study_plan/widgets/plan_calendar.dart';

final today = CalendarDate(2026, 12, 6);

StudyPlanView plan() => StudyPlanView(
  id: 'p',
  courseId: 'c',
  examDate: CalendarDate(2027, 1, 20),
  hoursPerDay: const WeeklyHours.everyDay(2),
  startDate: today,
  fits: true,
  requiredHoursPerDay: 1,
  generatedAt: DateTime(2026, 12, 6),
  tasks: [
    StudyTaskView(
      id: 't1',
      date: today,
      phase: 'learn',
      type: 'learn',
      estimatedMinutes: 60,
    ),
    StudyTaskView(
      id: 't2',
      date: CalendarDate(2027, 1, 10),
      phase: 'final',
      type: 'review',
      estimatedMinutes: 60,
    ),
  ],
);

Color? fillOf(WidgetTester tester, CalendarDate d) {
  final box = tester.widget<Container>(
    find
        .descendant(
          of: find.byKey(ValueKey('month-day-$d')),
          matching: find.byType(Container),
        )
        .first,
  );
  return (box.decoration as BoxDecoration?)?.color;
}

void main() {
  Future<void> pump(
    WidgetTester tester, {
    double width = 1200,
    void Function(CalendarDate)? onSelect,
  }) async {
    tester.view.physicalSize = Size(width, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    CalendarDate? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => CalendarWithMonth(
                plans: [plan()],
                today: today,
                selected: selected,
                onSelect: (d) {
                  setState(() => selected = d);
                  onSelect?.call(d);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('shows this month beside the big calendar, in its colours', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('December 2026'), findsOneWidget);
    final small = tester.getRect(find.byType(MonthCalendar));
    final big = tester.getRect(find.byType(PlanCalendar));
    expect(small.left, greaterThan(big.right));
    // A learn day is tinted, a free day isn't.
    expect(fillOf(tester, today), isNotNull);
    expect(fillOf(tester, CalendarDate(2026, 12, 2)), isNull);
  });

  testWidgets('arrows go to the next month, with exam and phase colours', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Next month'));
    await tester.pump();
    expect(find.text('January 2027'), findsOneWidget);
    final palette = AppPalette.of(tester.element(find.byType(MonthCalendar)));
    expect(fillOf(tester, CalendarDate(2027, 1, 20)), palette.ink);
    expect(fillOf(tester, CalendarDate(2027, 1, 10)), isNotNull);
    await tester.tap(find.byTooltip('Back to this month'));
    await tester.pump();
    expect(find.text('December 2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous month'));
    await tester.pump();
    expect(find.text('November 2026'), findsOneWidget);
  });

  testWidgets('picking a day selects it', (tester) async {
    CalendarDate? picked;
    await pump(tester, onSelect: (d) => picked = d);
    await tester.tap(
      find.byKey(ValueKey('month-day-${CalendarDate(2026, 12, 9)}')),
    );
    await tester.pumpAndSettle();
    expect(picked, CalendarDate(2026, 12, 9));
  });

  testWidgets('narrow: above the big calendar, no overflow', (tester) async {
    await pump(tester, width: 500);
    final small = tester.getRect(find.byType(MonthCalendar));
    final big = tester.getRect(find.byType(PlanCalendar));
    expect(small.bottom, lessThanOrEqualTo(big.top));
    expect(tester.takeException(), isNull);
  });
}
