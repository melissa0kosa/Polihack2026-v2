import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/app/routes.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/features/shell/top_bar.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/moodle/moodle_account.dart';

Future<void> pumpApp(
  WidgetTester tester, {
  required Size size,
  String initialLocation = '/today',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        // In memory instead of a file in the app support directory.
        appDatabaseProvider.overrideWith((ref) {
          final db = AppDatabase(
            // Widget tests fail on timers left after dispose.
            DatabaseConnection(
              NativeDatabase.memory(),
              closeStreamsSynchronously: true,
            ),
          );
          ref.onDispose(db.close);
          return db;
        }),
        // The OS credential store is a platform plugin, not available in widget tests.
        moodleTokenStoreProvider.overrideWithValue(InMemoryMoodleTokenStore()),
      ],
      child: StudyApp(initialLocation: initialLocation),
    ),
  );
  await tester.pumpAndSettle();
}

Finder appBarTitle(String text) =>
    find.descendant(of: find.byType(AppBar), matching: find.text(text));

Finder navItem(Type navType, String label) =>
    find.descendant(of: find.byType(navType), matching: find.text(label));

void main() {
  const large = Size(1400, 900);
  const medium = Size(800, 600);
  const small = Size(400, 800);

  testWidgets('large window: extended sidebar reaches every section', (
    tester,
  ) async {
    await pumpApp(tester, size: large);

    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.extended, isTrue);
    expect(find.byType(NavigationBar), findsNothing);
    expect(appBarTitle('Today'), findsOneWidget);

    for (final d in appDestinations) {
      await tester.tap(navItem(NavigationRail, d.label));
      await tester.pumpAndSettle();
      expect(appBarTitle(d.label), findsOneWidget, reason: d.label);
      expect(
        tester
            .widget<NavigationRail>(find.byType(NavigationRail))
            .selectedIndex,
        appDestinations.indexOf(d),
      );
    }
  });

  testWidgets('medium window: compact sidebar with labels', (tester) async {
    await pumpApp(tester, size: medium);

    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.extended, isFalse);
    expect(rail.labelType, NavigationRailLabelType.all);

    await tester.tap(navItem(NavigationRail, 'Sources'));
    await tester.pumpAndSettle();
    expect(appBarTitle('Sources'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('small window: bottom navigation reaches every section', (
    tester,
  ) async {
    await pumpApp(tester, size: small);

    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);

    for (final d in appDestinations.reversed) {
      await tester.tap(navItem(NavigationBar, d.label));
      await tester.pumpAndSettle();
      expect(appBarTitle(d.label), findsOneWidget, reason: d.label);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('resizing switches layout and keeps the section', (tester) async {
    await pumpApp(tester, size: large, initialLocation: '/plan');
    expect(appBarTitle('Study plan'), findsOneWidget);

    tester.view.physicalSize = small;
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(appBarTitle('Study plan'), findsOneWidget);
  });

  testWidgets('root opens Today', (tester) async {
    await pumpApp(tester, size: large, initialLocation: '/');
    expect(appBarTitle('Today'), findsOneWidget);
  });

  testWidgets('unknown address shows not found with a way back', (
    tester,
  ) async {
    await pumpApp(tester, size: large, initialLocation: '/does-not-exist');
    expect(find.text('Page not found'), findsOneWidget);

    await tester.tap(find.text('Go to Courses'));
    await tester.pumpAndSettle();
    expect(appBarTitle('Courses'), findsOneWidget);
  });

  testWidgets('short window: sidebar does not overflow', (tester) async {
    await pumpApp(tester, size: const Size(800, 300));
    expect(tester.takeException(), isNull);

    // The last destination is below the fold: scroll the sidebar to it.
    final settings = navItem(NavigationRail, 'Settings');
    await tester.ensureVisible(settings);
    await tester.pumpAndSettle();
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(appBarTitle('Settings'), findsOneWidget);
  });

  for (final (location, title) in [
    ('/courses/c/quiz', 'Course quiz'),
    ('/courses/c/lectures/l/quiz', 'Quiz'),
  ]) {
    testWidgets('quiz route $location opens the quiz', (tester) async {
      await pumpApp(tester, size: large, initialLocation: location);
      expect(appBarTitle(title), findsOneWidget);
      expect(find.text('Page not found'), findsNothing);
    });
  }

  testWidgets('theme can be switched in Settings', (tester) async {
    await pumpApp(tester, size: large, initialLocation: '/settings');

    Brightness brightness() =>
        Theme.of(tester.element(find.byType(SegmentedButton<ThemeMode>)))
            .brightness;

    Finder segment(String label) => find.descendant(
      of: find.byType(SegmentedButton<ThemeMode>),
      matching: find.text(label),
    );

    await tester.tap(segment('Dark'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);

    await tester.tap(segment('Light'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.light);

    expect(find.textContaining('Supabase not configured'), findsOneWidget);
  });

  testWidgets('top bar switches theme and the dyslexia font', (tester) async {
    await pumpApp(tester, size: large);

    ThemeData theme() => Theme.of(tester.element(find.byType(StudyTopBar)));
    Finder topBar(String text) => find.descendant(
      of: find.byType(StudyTopBar),
      matching: find.text(text),
    );

    expect(find.text('MS Teams'), findsOneWidget);
    expect(find.text('Moodle'), findsOneWidget);
    expect(find.text('Canvas'), findsOneWidget);

    await tester.tap(topBar('Dark'));
    await tester.pumpAndSettle();
    expect(theme().brightness, Brightness.dark);
    expect(theme().scaffoldBackgroundColor, AppPalette.dark.background);

    await tester.tap(topBar('Light'));
    await tester.pumpAndSettle();
    expect(theme().scaffoldBackgroundColor, AppPalette.light.background);

    await tester.tap(find.text('Dyslexia Font: Off'));
    await tester.pumpAndSettle();
    expect(find.text('Dyslexia Font: On'), findsOneWidget);
    expect(theme().textTheme.bodyMedium?.fontFamily, AppTheme.dyslexicFont);
    expect(theme().textTheme.bodyMedium?.height, 1.65);
    expect(theme().extension<AppPalette>()?.dyslexic, isTrue);

    await tester.tap(find.text('Dyslexia Font: On'));
    await tester.pumpAndSettle();
    expect(
      theme().textTheme.bodyMedium?.fontFamily,
      isNot(AppTheme.dyslexicFont),
    );
  });
}
