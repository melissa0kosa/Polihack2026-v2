import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/features/account/data/account_providers.dart';
import 'package:study_app/features/account/data/account_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_app/features/account/data/remember_me.dart';
import 'package:study_app/features/account/widgets/account_section.dart';

import 'fake_accounts.dart';

void main() {
  late FakeAccounts accounts;

  setUp(() {
    accounts = FakeAccounts();
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pump(WidgetTester tester, {AccountService? service}) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountServiceProvider.overrideWithValue(service ?? accounts),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Padding(padding: EdgeInsets.all(16), child: AccountSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('local-only build says accounts are unavailable', (tester) async {
    await pump(tester, service: const UnavailableAccountService());
    expect(find.textContaining('not available'), findsOneWidget);
    expect(find.text('Sign in'), findsNothing);
  });

  testWidgets('no sign-in form here: that is on the welcome screen', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Not signed in.'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
  });

  testWidgets('"Stay signed in" can be turned off and is saved', (
    tester,
  ) async {
    accounts.current = const AccountUser(email: 'ana@uni.edu');
    await pump(tester);
    final tile = find.widgetWithText(SwitchListTile, 'Stay signed in');
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(RememberMe.key), isFalse);
  });

  testWidgets('sign out with everything synced', (tester) async {
    accounts.current = const AccountUser(email: 'ana@uni.edu');
    await pump(tester);
    await tapText(tester, 'Sign out');
    expect(find.textContaining('stay in your account'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Sign out'),
      ),
    );
    await tester.pumpAndSettle();
    expect(accounts.calls, ['signOut']);
    expect(find.text('Not signed in.'), findsOneWidget);
  });

  testWidgets('cancel keeps you signed in', (tester) async {
    accounts.current = const AccountUser(email: 'ana@uni.edu');
    await pump(tester);
    await tapText(tester, 'Sign out');
    await tapText(tester, 'Cancel');
    expect(accounts.calls, isEmpty);
    expect(find.text('ana@uni.edu'), findsOneWidget);
  });

  testWidgets('unsynced changes: sync first, then sign out', (tester) async {
    accounts
      ..current = const AccountUser(email: 'ana@uni.edu')
      ..unsynced = 3;
    await pump(tester);
    await tapText(tester, 'Sign out');
    expect(
      find.textContaining('3 changes have not been synced'),
      findsOneWidget,
    );
    await tapText(tester, 'Sync, then sign out');
    expect(accounts.calls, ['sync', 'signOut']);
  });

  testWidgets('sync fails: stays signed in', (tester) async {
    accounts
      ..current = const AccountUser(email: 'ana@uni.edu')
      ..unsynced = 1
      ..unsyncedAfterSync = 1;
    await pump(tester);
    await tapText(tester, 'Sign out');
    expect(find.textContaining('1 change has not'), findsOneWidget);
    await tapText(tester, 'Sync, then sign out');
    expect(accounts.calls, ['sync']);
    expect(find.textContaining('still signed in'), findsOneWidget);

    // Signing out anyway is still possible.
    await tapText(tester, 'Sign out');
    await tapText(tester, 'Sign out anyway');
    expect(accounts.calls.last, 'signOut');
  });

  testWidgets('narrow window has no overflow', (tester) async {
    accounts.current = const AccountUser(
      email: 'a.very.long.student.name@students.university.example.edu',
    );
    await pump(tester);
    tester.view.physicalSize = const Size(340, 700);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('profile (#299)', () {
    testWidgets('shows the name, then the email; initial from the name', (
      tester,
    ) async {
      accounts.current = const AccountUser(
        email: 'ana@example.com',
        name: 'Maria Pop',
      );
      await pump(tester);
      expect(find.text('Maria Pop'), findsOneWidget);
      expect(find.text('ana@example.com'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CircleAvatar),
          matching: find.text('M'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('without a name it offers to add one', (tester) async {
      accounts.current = const AccountUser(email: 'ana@example.com');
      await pump(tester);
      expect(find.text('Add your name'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CircleAvatar),
          matching: find.text('A'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Edit name saves the trimmed name; empty is not allowed', (
      tester,
    ) async {
      accounts.current = const AccountUser(
        email: 'ana@example.com',
        name: 'Maria',
      );
      await pump(tester);
      await tapText(tester, 'Edit name');

      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      final save = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save'),
      );
      expect(save.onPressed, isNull);

      await tester.enterText(find.byType(TextField), '  Maria Pop ');
      await tester.pump();
      await tapText(tester, 'Save');

      expect(accounts.calls, contains('updateName Maria Pop'));
      expect(find.text('Maria Pop'), findsOneWidget);
    });

    testWidgets('Cancel changes nothing', (tester) async {
      accounts.current = const AccountUser(
        email: 'ana@example.com',
        name: 'Maria',
      );
      await pump(tester);
      await tapText(tester, 'Edit name');
      await tester.enterText(find.byType(TextField), 'Someone else');
      await tapText(tester, 'Cancel');
      expect(accounts.calls, isNot(contains(startsWith('updateName'))));
      expect(find.text('Maria'), findsOneWidget);
    });

    testWidgets('a failed save shows the error', (tester) async {
      accounts.current = const AccountUser(email: 'ana@example.com');
      accounts.updateNameError = AccountErrorCode.network;
      await pump(tester);
      await tapText(tester, 'Edit name');
      await tester.enterText(find.byType(TextField), 'Maria');
      await tester.pump();
      await tapText(tester, 'Save');
      expect(
        find.text(const AccountException(AccountErrorCode.network).message),
        findsOneWidget,
      );
      expect(find.text('Add your name'), findsOneWidget);
    });

    testWidgets('narrow window: no overflow', (tester) async {
      accounts.current = const AccountUser(
        email: 'a.very.long.address.for.testing@university.example.com',
        name: 'A rather long first name and a long family name too',
      );
      await pump(tester);
      tester.view.physicalSize = const Size(320, 900);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
