import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/planner/activity.dart';
import 'package:study_app/features/study_plan/data/plan_changes.dart';
import 'package:study_app/features/study_plan/widgets/plan_notes.dart';

void main() {
  const titles = {'l1': 'Heaps.pdf', 'l2': 'Sorting.pdf', 'l3': 'Graphs.pdf'};
  const courses = {'c2': 'Linear Algebra'};

  List<String> why(List<PlanAdjustment> a) => whyPlanChanged(
    a,
    lectureTitles: titles,
    courseNames: courses,
    thisYear: 2026,
  );

  group('whyPlanChanged', () {
    test('nothing changed: no sentences', () {
      expect(why(const []), isEmpty);
    });

    test('one sentence per code (contracts §2.11)', () {
      expect(why([PlanAdjustment.pace(1.4)]), [
        'Learning takes you longer than estimated, so it gets more time.',
      ]);
      expect(why([PlanAdjustment.pace(0.7)]), [
        'You learn faster than estimated, so learning gets less time.',
      ]);
      expect(
        why([
          PlanAdjustment.hoursMismatch(plannedMinutes: 600, actualMinutes: 360),
        ]),
        ['You planned 10 h a week but study about 6 h.'],
      );
      expect(why([PlanAdjustment.behind(90, lectureId: 'l1')]), [
        '1 h 30 min left from earlier days, moved to the next ones.',
      ]);
      expect(why([PlanAdjustment.skippedWeekday(DateTime.monday)]), [
        'You often skip Mondays, so less is planned then.',
      ]);
      expect(why([PlanAdjustment.restDay(DateTime.sunday)]), [
        'Nothing on Sundays: your rest days.',
      ]);
      expect(why([PlanAdjustment.weakLecture('l1')]), [
        'Extra review for Heaps.pdf.',
      ]);
      expect(why([PlanAdjustment.strongLecture('l2')]), [
        'Less review for Sorting.pdf: you know it well.',
      ]);
      expect(why([PlanAdjustment.aiWeight('l1', 1.5)]), [
        'AI suggestion: more time for Heaps.pdf.',
      ]);
      expect(
        why(const [
          PlanAdjustment('break_date', {'date': '2026-12-24', 'minutes': 60}),
        ]),
        ['Break on Thu 24 Dec: its work moved to other days.'],
      );
      expect(
        why(const [
          PlanAdjustment('exam_clash', {
            'course_id': 'c2',
            'date': '2026-12-14',
            'minutes': 30,
          }),
        ]),
        ['Linear Algebra’s exam is close, so it shares Mon 14 Dec.'],
      );
      expect(
        why(const [
          PlanAdjustment('dropped', {'lecture_id': 'l3', 'reason': 'strong'}),
        ]),
        ['Left out so the rest fits: Graphs.pdf.'],
      );
      expect(
        why(const [
          PlanAdjustment('ai_course_weight', {
            'course_id': 'c2',
            'factor': 0.6,
          }),
        ]),
        ['AI suggestion: less time for Linear Algebra.'],
      );
    });

    test('same kind of change becomes one sentence', () {
      expect(
        why([
          PlanAdjustment.weakLecture('l1'),
          PlanAdjustment.weakLecture('l2'),
          PlanAdjustment.restDay(DateTime.saturday),
          PlanAdjustment.restDay(DateTime.sunday),
          PlanAdjustment.behind(30, lectureId: 'l1'),
          PlanAdjustment.behind(45),
        ]),
        [
          '1 h 15 min left from earlier days, moved to the next ones.',
          'Nothing on Saturdays and Sundays: your rest days.',
          'Extra review for Heaps.pdf and Sorting.pdf.',
        ],
      );
    });

    test('long lists are cut', () {
      final many = {for (var i = 0; i < 6; i++) 'x$i': 'L$i'};
      expect(
        whyPlanChanged([
          for (final id in many.keys) PlanAdjustment.weakLecture(id),
        ], lectureTitles: many),
        ['Extra review for L0, L1, L2 and 3 more.'],
      );
    });

    test('unknown codes, unknown lectures and broken fields are left out', () {
      expect(
        why(const [
          PlanAdjustment('something_new', {'x': 1}),
          PlanAdjustment('weak_lecture', {'lecture_id': 'gone'}),
          PlanAdjustment('break_date', {'date': 'not a date'}),
          PlanAdjustment('pace', {'factor': 'fast'}),
          PlanAdjustment('pace', {'factor': 1.0}),
          PlanAdjustment('skipped_weekday', {'weekday': 'funday'}),
        ]),
        isEmpty,
      );
    });
  });

  group('PlanNotes', () {
    Future<void> pump(
      WidgetTester tester,
      Widget child, {
      Size size = const Size(800, 600),
    }) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      return tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.light),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      );
    }

    testWidgets('nothing to say: nothing shown', (tester) async {
      await pump(tester, const PlanNotes(changes: [], advice: '  '));
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('AI suggestion is marked as one', (tester) async {
      await pump(
        tester,
        const PlanNotes(changes: [], advice: 'Start with heaps today.'),
      );
      expect(find.text('AI suggestion'), findsOneWidget);
      expect(find.text('Start with heaps today.'), findsOneWidget);
      expect(find.text('Why the plan changed'), findsNothing);
    });

    testWidgets('one change shown as is, several fold out', (tester) async {
      await pump(tester, const PlanNotes(changes: ['Only one.']));
      expect(find.text('Why the plan changed'), findsOneWidget);
      expect(find.text('Only one.'), findsOneWidget);

      await pump(tester, const PlanNotes(changes: ['First.', 'Second.']));
      expect(find.text('2 changes'), findsOneWidget);
      expect(find.text('First.'), findsNothing);
      await tester.tap(find.text('Why the plan changed'));
      await tester.pumpAndSettle();
      expect(find.text('First.'), findsOneWidget);
      expect(find.text('Second.'), findsOneWidget);
    });

    testWidgets('left-out lectures, each with Plan it anyway', (tester) async {
      ({String id, String title})? planned;
      await pump(
        tester,
        PlanNotes(
          changes: const [],
          leftOut: const [
            (id: 'l2', title: 'Sorting.pdf'),
            (id: 'l3', title: 'Graphs.pdf'),
          ],
          onPlanAnyway: (l) => planned = l,
        ),
      );
      expect(find.text('Left out so the rest fits'), findsOneWidget);
      expect(find.text('Plan it anyway'), findsNWidgets(2));
      await tester.tap(find.text('Plan it anyway').last);
      expect(planned?.id, 'l3');
    });

    testWidgets('small window: no overflow', (tester) async {
      await pump(
        tester,
        PlanNotes(
          advice: 'A long suggestion. ' * 10,
          changes: ['A long reason. ' * 8, 'Another.'],
        ),
        size: const Size(320, 800),
      );
      await tester.tap(find.text('Why the plan changed'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
