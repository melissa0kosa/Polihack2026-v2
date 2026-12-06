import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/features/shell/app_shell.dart' show sidebarHidden;
import 'package:study_app/app/app.dart';
import 'package:study_app/app/routes.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/app/theme_mode.dart';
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

/// The Settings list (the sidebar has its own scrollable too).
Finder settingsList() => find
    .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
    .first;

Future<void> tapInSettings(WidgetTester tester, Finder target) async {
  target = target.first;
  await tester.scrollUntilVisible(target, 100, scrollable: settingsList());
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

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

    // Settings is in the profile menu, not the sidebar.
    expect(navItem(NavigationRail, 'Settings'), findsNothing);
    for (final d in appDestinations.where(
      (d) => !sidebarHidden.contains(d.path),
    )) {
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

    await tester.tap(navItem(NavigationRail, 'Study plan'));
    await tester.pumpAndSettle();
    expect(appBarTitle('Study plan'), findsOneWidget);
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
    final plan = navItem(NavigationRail, 'Study plan');
    await tester.ensureVisible(plan);
    await tester.pumpAndSettle();
    await tester.tap(plan);
    await tester.pumpAndSettle();
    expect(appBarTitle('Study plan'), findsOneWidget);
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
  });

  testWidgets('Account: not syncing when signed out', (tester) async {
    await pumpApp(tester, size: large, initialLocation: '/settings/account');
    await tester.pumpAndSettle();
    expect(find.text('Not syncing'), findsOneWidget);
  });

  testWidgets('Settings: appearance and reading, links to the other pages', (
    tester,
  ) async {
    await pumpApp(tester, size: large, initialLocation: '/settings');
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ListView),
        matching: find.text('Profile'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(ListView),
        matching: find.text('Study plan'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(of: find.byType(ListView), matching: find.text('Sync')),
      findsNothing,
    );
    for (final (link, title) in [
      ('Account', 'Account'),
      ('Preferences', 'Preferences'),
      ('Subscription', 'Subscription'),
    ]) {
      await tester.tap(
        find.descendant(of: find.byType(ListTile), matching: find.text(link)),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, title), findsOneWidget, reason: link);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('/settings/account opens the Account page', (tester) async {
    await pumpApp(tester, size: large, initialLocation: '/settings/account');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Account'), findsOneWidget);
    expect(find.text('Sync'), findsOneWidget);
  });

  testWidgets('/settings/preferences opens the Preferences page', (
    tester,
  ) async {
    await pumpApp(
      tester,
      size: large,
      initialLocation: '/settings/preferences',
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Preferences'), findsOneWidget);
    expect(find.text('Reminders and sessions'), findsOneWidget);
  });

  testWidgets('profile menu: /settings/usage opens Usage (#299)', (
    tester,
  ) async {
    await pumpApp(tester, size: large, initialLocation: '/settings/usage');
    await tester.pumpAndSettle();
    expect(find.text('Lectures ready'), findsOneWidget);
  });

  testWidgets('profile menu: /settings/subscriptions opens Subscription', (
    tester,
  ) async {
    await pumpApp(
      tester,
      size: large,
      initialLocation: '/settings/subscriptions',
    );
    await tester.pumpAndSettle();
    expect(find.text('Free beta'), findsOneWidget);
  });

  testWidgets('Settings: reading font, spacing, size and motion', (
    tester,
  ) async {
    await pumpApp(tester, size: large, initialLocation: '/settings');

    ThemeData theme() => Theme.of(tester.element(find.text('Preview')));
    MediaQueryData media() =>
        MediaQuery.of(tester.element(find.text('Preview')));

    expect(theme().scaffoldBackgroundColor, AppPalette.light.background);
    expect(theme().textTheme.bodyMedium?.height, LineSpacing.normal.height);

    await tapInSettings(tester, find.text('OpenDyslexic'));
    expect(theme().textTheme.bodyMedium?.fontFamily, 'OpenDyslexic');
    expect(theme().extension<AppPalette>()?.leftAlignReading, isTrue);

    await tapInSettings(tester, find.text('Atkinson Hyperlegible'));
    expect(theme().textTheme.bodyMedium?.fontFamily, 'Atkinson Hyperlegible');

    await tapInSettings(tester, find.text('Relaxed'));
    expect(theme().textTheme.bodyMedium?.height, LineSpacing.relaxed.height);

    await tapInSettings(tester, find.text('Wider letter spacing'));
    expect(theme().textTheme.bodyMedium?.letterSpacing, greaterThan(0.5));

    await tapInSettings(tester, find.text('XL'));
    expect(media().textScaler.scale(10), closeTo(13, 0.01));

    await tapInSettings(tester, find.text('Reduce motion'));
    expect(media().disableAnimations, isTrue);

    const reset = 'Reset reading and study settings';
    await tapInSettings(tester, find.text(reset));
    // The preview has scrolled out of the list by now: read from the button.
    final after = MediaQuery.of(tester.element(find.text(reset)));
    expect(after.disableAnimations, isFalse);
    expect(after.textScaler.scale(10), closeTo(10, 0.01));
  });

  testWidgets('Settings: light and dark theme, no colour palettes', (
    tester,
  ) async {
    await pumpApp(tester, size: large, initialLocation: '/settings');
    ThemeData theme() => Theme.of(tester.element(find.text('Preview')));

    expect(find.text('Coastal blue'), findsNothing);
    expect(find.text('Rose'), findsNothing);
    expect(theme().colorScheme.primary, AppPalette.light.ink);

    await tapInSettings(
      tester,
      find.descendant(
        of: find.byType(SegmentedButton<ThemeMode>),
        matching: find.text('Dark'),
      ),
    );
    expect(theme().scaffoldBackgroundColor, AppPalette.dark.background);
    expect(theme().colorScheme.primary, AppPalette.dark.accent);
  });

  testWidgets('Courses show where lectures come from', (tester) async {
    await pumpApp(tester, size: large, initialLocation: '/courses');
    expect(find.text('Lecture sources'), findsOneWidget);
    expect(find.text('No folder yet'), findsOneWidget);
    expect(find.text('Not connected'), findsOneWidget);
    // Canvas can't be connected yet: its button is disabled.
    expect(find.text('Coming soon'), findsOneWidget);
    final canvas = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Connect').last,
    );
    expect(canvas.onPressed, isNull);

    expect(navItem(NavigationRail, 'Sources'), findsNothing);

    // Each source opens its own page, inside Courses, with a way back.
    await tester.tap(find.text('Connect').first);
    await tester.pumpAndSettle();
    expect(appBarTitle('Moodle'), findsOneWidget);
    expect(find.text('Moodle address'), findsOneWidget);
    expect(find.text('Watched folders'), findsNothing);
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      appDestinations.indexWhere((d) => d.path == '/courses'),
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(appBarTitle('Courses'), findsOneWidget);

    await tester.tap(find.text('Add folder'));
    await tester.pumpAndSettle();
    expect(appBarTitle('Teams / OneDrive folders'), findsOneWidget);
    expect(find.text('Watched folders'), findsOneWidget);
    expect(find.text('Moodle address'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(appBarTitle('Courses'), findsOneWidget);

    await tester.tap(navItem(NavigationRail, 'Today'));
    await tester.pumpAndSettle();
    expect(find.text('Lecture sources', skipOffstage: true), findsNothing);
  });

  testWidgets('/sources opens Sources under Courses', (tester) async {
    await pumpApp(tester, size: large, initialLocation: '/sources');
    expect(appBarTitle('Sources'), findsOneWidget);
    expect(find.text('Watched folders'), findsOneWidget);
  });
}
