import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/moodle/moodle_account.dart';
import 'package:study_app/features/account/data/account_providers.dart';
import 'package:study_app/features/account/data/account_service.dart';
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

void main() {
  const large = Size(1400, 900);
  const medium = Size(900, 700);

  testWidgets('wide sidebar: Sparq mark and Fredoka wordmark (#297)', (
    tester,
  ) async {
    await pumpApp(tester, size: large);
    final rail = find.byType(NavigationRail);
    expect(
      find.descendant(of: rail, matching: find.byType(BrandLogo)),
      findsOneWidget,
    );
    final name = tester.widget<Text>(
      find.descendant(of: rail, matching: find.text(Brand.name)),
    );
    expect(name.style?.fontFamily, Brand.font);
    expect(name.style?.fontWeight, FontWeight.w500);
    // Read once, as the name only.
    expect(find.bySemanticsLabel(Brand.name), findsOneWidget);
    expect(find.bySemanticsLabel('${Brand.name} logo'), findsNothing);
  });

  testWidgets('narrow rail: only the mark', (tester) async {
    await pumpApp(tester, size: medium);
    final rail = find.byType(NavigationRail);
    expect(
      find.descendant(of: rail, matching: find.byType(BrandLogo)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rail, matching: find.text(Brand.name)),
      findsNothing,
    );
    expect(find.bySemanticsLabel(Brand.name), findsOneWidget);
  });

  testWidgets('signed out: Profile at the bottom opens the menu', (
    tester,
  ) async {
    await pumpApp(tester, size: large);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Not signed in'), findsOneWidget);
    expect(find.byIcon(Icons.person_outline), findsOneWidget);

    // Below every destination, at the bottom of the sidebar.
    final profile = tester.getRect(find.byType(ProfileButton));
    final plan = tester.getRect(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Study plan'),
      ),
    );
    expect(profile.top, greaterThan(plan.bottom));
    expect(profile.bottom, greaterThan(large.height - 40));

    await tester.tap(find.byType(ProfileButton));
    await tester.pumpAndSettle();
    // A menu of the account pages (#299).
    for (final item in ProfileButton.items) {
      expect(find.widgetWithText(MenuItemButton, item.label), findsOneWidget);
    }
    await tester.tap(find.widgetWithText(MenuItemButton, 'Settings'));
    await tester.pumpAndSettle();
    expect(appBarTitle('Settings'), findsOneWidget);
    expect(find.byType(MenuItemButton), findsNothing);
  });

  testWidgets('the menu stays inside the labelled sidebar', (tester) async {
    await pumpApp(tester, size: large);
    await tester.tap(find.byType(ProfileButton));
    await tester.pumpAndSettle();
    final sidebar = tester.getRect(find.byType(NavigationRail));
    final logOut = find.widgetWithText(MenuItemButton, 'Settings');
    expect(tester.getRect(logOut).right, lessThanOrEqualTo(sidebar.right));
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
    // Signed out: no Log out.
    expect(find.byType(MenuItemButton), findsNWidgets(4));
    expect(find.text('Log out'), findsNothing);
    await tester.tap(find.byType(ProfileButton), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
  });

  testWidgets('signed in: initial and email', (tester) async {
    await pumpApp(
      tester,
      size: large,
      user: const AccountUser(email: 'ana.pop@student.ro'),
    );
    expect(find.text('A'), findsOneWidget);
    expect(find.text('ana.pop@student.ro'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Profile, ana.pop@student.ro'),
      findsOneWidget,
    );
  });

  testWidgets('with a name: name, email and its initial (#299)', (
    tester,
  ) async {
    await pumpApp(
      tester,
      size: large,
      user: const AccountUser(email: 'ana.pop@student.ro', name: 'Maria Pop'),
    );
    expect(find.text('M'), findsOneWidget);
    expect(find.text('Maria Pop'), findsOneWidget);
    expect(find.text('ana.pop@student.ro'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Profile, Maria Pop, ana.pop@student.ro'),
      findsOneWidget,
    );
  });

  testWidgets('a blank name counts as none', (tester) async {
    await pumpApp(
      tester,
      size: large,
      user: const AccountUser(email: 'ana.pop@student.ro', name: '  '),
    );
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('narrow rail: avatar with a tooltip opens the menu', (
    tester,
  ) async {
    await pumpApp(
      tester,
      size: medium,
      user: const AccountUser(email: 'ana.pop@student.ro'),
    );
    expect(find.text('ana.pop@student.ro'), findsNothing);
    expect(find.byTooltip('Profile · ana.pop@student.ro'), findsOneWidget);

    await tester.tap(find.byTooltip('Profile · ana.pop@student.ro'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Preferences'));
    await tester.pumpAndSettle();
    expect(appBarTitle('Preferences'), findsOneWidget);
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
