import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/app/routes.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/moodle/moodle_account.dart';
import 'package:study_app/features/account/data/account_providers.dart';
import 'package:study_app/features/account/data/account_service.dart';
import 'package:study_app/features/shell/app_shell.dart';
import 'package:study_app/features/shell/profile_button.dart';
import 'package:study_app/features/welcome/brand.dart';

import '../account/fake_accounts.dart';

Future<void> pumpApp(
  WidgetTester tester, {
  required Size size,
  AccountUser? user,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWith((ref) {
          final db = AppDatabase(
            DatabaseConnection(
              NativeDatabase.memory(),
              closeStreamsSynchronously: true,
            ),
          );
          ref.onDispose(db.close);
          return db;
        }),
        moodleTokenStoreProvider.overrideWithValue(InMemoryMoodleTokenStore()),
        accountUserProvider.overrideWith((ref) => Stream.value(user)),
      ],
      child: const StudyApp(initialLocation: '/today'),
    ),
  );
  await tester.pumpAndSettle();
}

/// Only the profile button, signed in with [accounts], in a small router.
Future<void> pumpMenu(WidgetTester tester, FakeAccounts accounts) async {
  tester.view.physicalSize = const Size(900, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  accounts.current = const AccountUser(email: 'ana.pop@student.ro');
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: ProfileButton(extended: true),
          ),
        ),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        accountServiceProvider.overrideWithValue(accounts),
        accountUserProvider.overrideWith((ref) => accounts.watchUser()),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byType(ProfileButton));
  await tester.pumpAndSettle();
}

Finder appBarTitle(String text) =>
    find.descendant(of: find.byType(AppBar), matching: find.text(text));

/// A destination in the panel, by its label (text or, icons only, tooltip).
Finder navItem(String label) => find.descendant(
  of: find.byType(FloatingNavPanel),
  matching: find.bySemanticsLabel(label),
);

void main() {
  const large = Size(1400, 900);
  const medium = Size(900, 700);
  const small = Size(380, 760);

  testWidgets('floating panel at the bottom: no sidebar, no fixed bar (#362)', (
    tester,
  ) async {
    for (final size in [large, medium, small]) {
      await pumpApp(tester, size: size);
      expect(find.byType(NavigationRail), findsNothing, reason: '$size');
      expect(find.byType(NavigationBar), findsNothing, reason: '$size');
      final panel = tester.getRect(find.byType(FloatingNavPanel));
      // Centred, with space below and at the sides: it floats.
      expect(panel.center.dx, closeTo(size.width / 2, 1), reason: '$size');
      expect(panel.bottom, lessThan(size.height - 8), reason: '$size');
      expect(panel.left, greaterThan(8), reason: '$size');
      expect(panel.right, lessThan(size.width - 8), reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  testWidgets('the page ends above the panel, so nothing hides behind it', (
    tester,
  ) async {
    await pumpApp(tester, size: large);
    final panel = tester.getRect(find.byType(FloatingNavPanel));
    final page = tester.getRect(find.byType(StatefulNavigationShell));
    expect(page.bottom, lessThanOrEqualTo(panel.top));
  });

  testWidgets('every section, highlighted when open', (tester) async {
    for (final size in [large, small]) {
      await pumpApp(tester, size: size);
      for (final (i, label) in ['Today', 'Courses', 'Study plan'].indexed) {
        await tester.tap(navItem(label));
        await tester.pumpAndSettle();
        expect(appBarTitle(label), findsOneWidget, reason: '$label $size');
        expect(
          tester
              .widget<FloatingNavPanel>(find.byType(FloatingNavPanel))
              .selectedIndex,
          i,
        );
      }
      // Settings is in the profile menu, not the panel.
      expect(navItem('Settings'), findsNothing);
    }
  });

  testWidgets('wide: labels and the Fredoka wordmark (#297)', (tester) async {
    await pumpApp(tester, size: large);
    final panel = find.byType(FloatingNavPanel);
    expect(
      find.descendant(of: panel, matching: find.text('Courses')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.byType(BrandLogo)),
      findsOneWidget,
    );
    final name = tester.widget<Text>(
      find.descendant(of: panel, matching: find.text(Brand.name)),
    );
    expect(name.style?.fontFamily, Brand.font);
    // Read once, as the name only.
    expect(find.bySemanticsLabel(Brand.name), findsOneWidget);
    expect(find.bySemanticsLabel('${Brand.name} logo'), findsNothing);
  });

  testWidgets('medium: labels, only the mark', (tester) async {
    await pumpApp(tester, size: medium);
    final panel = find.byType(FloatingNavPanel);
    expect(
      find.descendant(of: panel, matching: find.text('Courses')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.byType(BrandLogo)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text(Brand.name)),
      findsNothing,
    );
  });

  testWidgets('narrowest window with large text: the panel shrinks to fit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(300, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    String? tapped;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountUserProvider.overrideWith((ref) => Stream.value(null)),
        ],
        child: MaterialApp(
          theme: AppTheme.build(Brightness.light),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: FloatingNavPanel(
                  destinations: appDestinations.take(3).toList(),
                  selectedIndex: 0,
                  onSelected: (i) => tapped = appDestinations[i].label,
                  showLabels: true,
                  showBrand: true,
                  showWordmark: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final panel = tester.getRect(find.byType(FloatingNavPanel));
    expect(panel.left, greaterThanOrEqualTo(0));
    expect(panel.right, lessThanOrEqualTo(300));
    await tester.tap(find.text('Study plan'));
    expect(tapped, 'Study plan');
  });

  testWidgets('small: icons with tooltips, no brand', (tester) async {
    await pumpApp(tester, size: small);
    final panel = find.byType(FloatingNavPanel);
    expect(
      find.descendant(of: panel, matching: find.text('Courses')),
      findsNothing,
    );
    expect(find.byTooltip('Courses'), findsOneWidget);
    expect(
      find.descendant(of: panel, matching: find.byType(BrandLogo)),
      findsNothing,
    );
  });

  testWidgets('dark mode: the panel works the same', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await pumpApp(tester, size: medium);
    expect(find.byType(FloatingNavPanel), findsOneWidget);
    await tester.tap(navItem('Study plan'));
    await tester.pumpAndSettle();
    expect(appBarTitle('Study plan'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile in the panel: the menu opens upwards, on screen', (
    tester,
  ) async {
    for (final size in [large, small]) {
      await pumpApp(tester, size: size);
      final button = tester.getRect(find.byType(ProfileButton));
      final panel = tester.getRect(find.byType(FloatingNavPanel));
      expect(button.right, greaterThan(panel.center.dx), reason: '$size');
      await tester.tap(find.byType(ProfileButton));
      await tester.pumpAndSettle();
      for (final item in ProfileButton.items) {
        final r = tester.getRect(
          find.widgetWithText(MenuItemButton, item.label),
        );
        expect(r.bottom, lessThanOrEqualTo(panel.top), reason: '$size');
        expect(r.top, greaterThanOrEqualTo(0), reason: '$size');
        expect(r.left, greaterThanOrEqualTo(0), reason: '$size');
        expect(r.right, lessThanOrEqualTo(size.width), reason: '$size');
      }
    }
  });

  testWidgets('signed out: the menu says so, Settings opens', (tester) async {
    await pumpApp(tester, size: large);
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
    await tester.tap(find.byType(ProfileButton));
    await tester.pumpAndSettle();
    expect(find.text('Not signed in'), findsOneWidget);
    // Signed out: no Log out.
    expect(find.byType(MenuItemButton), findsNWidgets(4));
    expect(find.text('Log out'), findsNothing);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Settings'));
    await tester.pumpAndSettle();
    expect(appBarTitle('Settings'), findsOneWidget);
    expect(find.byType(MenuItemButton), findsNothing);
    // A page from the menu: no section highlighted.
    expect(
      tester
          .widget<FloatingNavPanel>(find.byType(FloatingNavPanel))
          .selectedIndex,
      isNull,
    );
  });

  testWidgets('each menu item opens its page', (tester) async {
    for (final (label, title) in [
      ('Account', 'Account'),
      ('Preferences', 'Preferences'),
      ('Manage subscription', 'Subscription'),
    ]) {
      await pumpApp(tester, size: large);
      await tester.tap(find.byType(ProfileButton));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, label));
      await tester.pumpAndSettle();
      expect(appBarTitle(title), findsOneWidget, reason: label);
    }
  });

  testWidgets('clicking the button again closes the menu', (tester) async {
    await pumpApp(tester, size: large);
    await tester.tap(find.byType(ProfileButton));
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNWidgets(4));
    await tester.tap(find.byType(ProfileButton), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
  });

  testWidgets('signed in: initial, tooltip, and the menu says who', (
    tester,
  ) async {
    await pumpApp(
      tester,
      size: large,
      user: const AccountUser(email: 'ana.pop@student.ro'),
    );
    expect(find.text('A'), findsOneWidget);
    expect(find.byTooltip('Profile · ana.pop@student.ro'), findsOneWidget);
    await tester.tap(find.byType(ProfileButton));
    await tester.pumpAndSettle();
    expect(find.text('ana.pop@student.ro'), findsOneWidget);
  });

  testWidgets('with a name: its initial, name and email (#299)', (
    tester,
  ) async {
    await pumpApp(
      tester,
      size: large,
      user: const AccountUser(email: 'ana.pop@student.ro', name: 'Maria Pop'),
    );
    expect(find.text('M'), findsOneWidget);
    expect(find.byTooltip('Maria Pop · ana.pop@student.ro'), findsOneWidget);
    await tester.tap(find.byType(ProfileButton));
    await tester.pumpAndSettle();
    expect(find.text('Maria Pop'), findsOneWidget);
  });

  testWidgets('a blank name counts as none', (tester) async {
    await pumpApp(
      tester,
      size: large,
      user: const AccountUser(email: 'ana.pop@student.ro', name: '  '),
    );
    expect(find.text('A'), findsOneWidget);
    expect(find.byTooltip('Profile · ana.pop@student.ro'), findsOneWidget);
  });

  testWidgets('menu: grouped by what each page is for, Log out last', (
    tester,
  ) async {
    await pumpMenu(tester, FakeAccounts());
    // Grouped by what each page is for, Log out last.
    final order = [
      'Your account',
      'Account',
      'Manage subscription',
      'The app',
      'Preferences',
      'Settings',
      'Log out',
    ];
    final tops = [
      for (final t in order)
        tester
            .getTopLeft(
              find
                  .descendant(
                    of: find.byType(Overlay).last,
                    matching: find.text(t),
                  )
                  .last,
            )
            .dy,
    ];
    expect(tops, [...tops]..sort(), reason: 'in this order: $order');
    expect(find.text('Usage'), findsNothing);
  });

  testWidgets('Log out asks first; Cancel keeps you signed in', (tester) async {
    final accounts = FakeAccounts();
    await pumpMenu(tester, accounts);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Log out'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(accounts.calls, isEmpty);
  });

  testWidgets('Log out with unsynced changes: Sync, then sign out', (
    tester,
  ) async {
    final accounts = FakeAccounts()..unsynced = 2;
    await pumpMenu(tester, accounts);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Log out'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('2 changes have not been synced'),
      findsOneWidget,
    );
    await tester.tap(find.text('Sync, then sign out'));
    await tester.pumpAndSettle();
    expect(accounts.calls, ['sync', 'signOut']);
  });

  testWidgets('sync fails: still signed in, and told why', (tester) async {
    final accounts = FakeAccounts()
      ..unsynced = 1
      ..unsyncedAfterSync = 1;
    await pumpMenu(tester, accounts);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Log out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync, then sign out'));
    await tester.pumpAndSettle();
    expect(accounts.calls, ['sync']);
    expect(find.textContaining('still signed in'), findsOneWidget);
  });
}
