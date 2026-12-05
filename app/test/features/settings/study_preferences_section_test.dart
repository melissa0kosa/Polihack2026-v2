import 'dart:math';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_preferences_repository.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/features/settings/widgets/study_preferences_section.dart';
import 'package:study_app/features/study_plan/data/study_plan_providers.dart';

void main() {
  late AppDatabase db;
  late StudyPreferencesRepository repo;

  setUp(() {
    db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    repo = StudyPreferencesRepository(db, random: Random(1));
  });
  tearDown(() => db.close());

  /// Lets the database write and the stream re-emit: they need real time.
  Future<void> drain(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(900, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          studyPreferencesRepositoryProvider.overrideWithValue(repo),
          planClockProvider.overrideWithValue(() => DateTime(2026, 12, 7, 9)),
        ],
        child: MaterialApp(
          theme: AppTheme.build(Brightness.light),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: StudyPreferencesSection(),
            ),
          ),
        ),
      ),
    );
    await drain(tester);
  }

  Future<StudyPreferences> saved(WidgetTester tester) async =>
      (await tester.runAsync(repo.load))!;

  testWidgets('shows the defaults', (tester) async {
    await pump(tester);
    expect(find.text('45 min'), findsOneWidget);
    expect(find.text('10 min'), findsOneWidget);
    final ai = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'AI suggestions'),
    );
    expect(ai.value, isFalse);
    final adapt = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Adapt to how I study'),
    );
    expect(adapt.value, isTrue);
  });

  testWidgets('every change is saved', (tester) async {
    await pump(tester);

    await tester.tap(find.byTooltip('Longer study block'));
    await drain(tester);
    expect(find.text('50 min'), findsOneWidget);

    await tester.tap(find.byTooltip('Shorter break'));
    await drain(tester);
    await tester.tap(find.text('Sun'));
    await drain(tester);
    await tester.tap(find.text('Hardest first'));
    await drain(tester);
    await tester.tap(find.text('More quizzes'));
    await drain(tester);
    await tester.tap(find.text('AI suggestions'));
    await drain(tester);
    await tester.tap(find.text('Adapt to how I study'));
    await drain(tester);

    final p = await saved(tester);
    expect(p.sessionMinutes, 50);
    expect(p.breakMinutes, 5);
    expect(p.restDays, {DateTime.sunday});
    expect(p.taskOrder, TaskOrder.hardestFirst);
    expect(p.mix, StudyMix.moreQuizzes);
    expect(p.aiAdvice, isTrue);
    expect(p.adaptToActivity, isFalse);

    // A rest day can be taken back.
    await tester.tap(find.text('Sun'));
    await drain(tester);
    expect((await saved(tester)).restDays, isEmpty);
  });

  testWidgets('limits: no break below 0, no block above 2 h', (tester) async {
    await tester.runAsync(
      () => repo.save(
        const StudyPreferences(sessionMinutes: 120, breakMinutes: 0),
      ),
    );
    await pump(tester);
    expect(find.text('2 h'), findsOneWidget);
    expect(find.text('None'), findsOneWidget);
    IconButton button(String tooltip) => tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      ),
    );
    expect(button('Longer study block').onPressed, isNull);
    expect(button('Shorter break').onPressed, isNull);
    expect(button('Shorter study block').onPressed, isNotNull);
  });

  testWidgets('breaks: added from a range, shown as one, removable', (
    tester,
  ) async {
    await tester.runAsync(
      () => repo.save(
        StudyPreferences(
          breakDates: {CalendarDate(2026, 12, 1), CalendarDate(2026, 12, 10)},
        ),
      ),
    );
    await pump(tester);
    // Past breaks aren't shown.
    expect(find.text('Thu 10 Dec'), findsOneWidget);
    expect(find.textContaining('1 Dec'), findsNothing);

    await tester.tap(find.text('Add break'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('24').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('26').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await drain(tester);

    expect(find.text('Thu 24 Dec – Sat 26 Dec'), findsOneWidget);
    expect(
      (await saved(tester)).breakDates,
      containsAll([
        CalendarDate(2026, 12, 10),
        CalendarDate(2026, 12, 24),
        CalendarDate(2026, 12, 25),
        CalendarDate(2026, 12, 26),
      ]),
    );

    await tester.tap(find.byTooltip('Remove break Thu 24 Dec – Sat 26 Dec'));
    await drain(tester);
    final left = (await saved(tester)).breakDates;
    expect(left, contains(CalendarDate(2026, 12, 10)));
    expect(left, isNot(contains(CalendarDate(2026, 12, 25))));
  });

  testWidgets('small window: no overflow', (tester) async {
    await pump(tester, size: const Size(340, 1400));
    expect(tester.takeException(), isNull);
  });
}
