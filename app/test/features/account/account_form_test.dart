import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_app/features/account/data/account_providers.dart';
import 'package:study_app/features/account/data/account_service.dart';
import 'package:study_app/features/account/data/remember_me.dart';
import 'package:study_app/features/account/widgets/account_form.dart';

import 'fake_accounts.dart';

void main() {
  late FakeAccounts accounts;
  late ProviderContainer container;

  setUp(() {
    accounts = FakeAccounts();
    SharedPreferences.setMockInitialValues({});
  });

  final typing = <bool>[];

  Future<void> pump(WidgetTester tester, {String? lockedEmail}) async {
    typing.clear();
    tester.view.physicalSize = const Size(600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container = ProviderContainer(
      overrides: [accountServiceProvider.overrideWithValue(accounts)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AccountForm(
                lockedEmail: lockedEmail,
                onPasswordTyping: typing.add,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester, String email, String password) async {
    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), email);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      password,
    );
  }

  Future<void> fillSignUp(
    WidgetTester tester, {
    String name = 'Ana Pop',
    String email = 'ana@uni.edu',
    String password = 'long enough',
    String? repeat,
  }) async {
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), name);
    await fill(tester, email, password);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Confirm password'),
      repeat ?? password,
    );
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  bool remembered() => container.read(rememberMeProvider).value!;

  testWidgets('sign in, remembered by default', (tester) async {
    await pump(tester);
    await fill(tester, ' ana@uni.edu ', 'secret');
    await tapText(tester, 'Log in');
    expect(accounts.calls, ['signIn ana@uni.edu']);
    expect(accounts.current?.email, 'ana@uni.edu');
    expect(remembered(), isTrue);
    expect(container.read(unlockedProvider), isTrue);
  });

  testWidgets('unticking "Remember me" is saved', (tester) async {
    await pump(tester);
    await fill(tester, 'ana@uni.edu', 'secret');
    await tapText(tester, 'Remember me');
    await tapText(tester, 'Log in');
    expect(remembered(), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(RememberMe.key), isFalse);
  });

  testWidgets('checks the email and password first', (tester) async {
    await pump(tester);
    await tapText(tester, 'Log in');
    expect(find.text('Enter your email'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);

    await fill(tester, 'not-an-email', 'x');
    await tapText(tester, 'Log in');
    expect(find.text('Not a valid email'), findsOneWidget);
    expect(accounts.calls, isEmpty);
  });

  testWidgets('wrong password shows the reason', (tester) async {
    accounts.signInError = AccountErrorCode.invalidCredentials;
    await pump(tester);
    await fill(tester, 'ana@uni.edu', 'nope');
    await tapText(tester, 'Log in');
    expect(find.text('Wrong email or password.'), findsOneWidget);
    expect(accounts.current, isNull);
  });

  testWidgets('create account signs in straight away', (tester) async {
    await pump(tester);
    await tapText(tester, 'New here? Create an account');
    expect(find.widgetWithText(FilledButton, 'Create account'), findsOneWidget);
    await fillSignUp(tester, password: 'short');
    await tapText(tester, 'Create account');
    expect(find.text('Use at least 8 characters'), findsOneWidget);

    await fillSignUp(tester, name: '  Ana Pop ');
    await tapText(tester, 'Create account');
    expect(accounts.calls, ['signUp ana@uni.edu Ana Pop']);
    // No email code step.
    expect(find.text('Check your email'), findsNothing);
    expect(accounts.current?.email, 'ana@uni.edu');
    expect(container.read(unlockedProvider), isTrue);
  });

  testWidgets('everything synced: "Use another account" signs out at once', (
    tester,
  ) async {
    accounts.current = const AccountUser(email: 'ana@uni.edu');
    await pump(tester, lockedEmail: 'ana@uni.edu');
    await tapText(tester, 'Use another account');
    expect(find.byType(AlertDialog), findsNothing);
    expect(accounts.calls, ['sync', 'signOut']);
    expect(accounts.current, isNull);
  });

  testWidgets('email already has an account: back to sign in, email kept', (
    tester,
  ) async {
    accounts.signUpError = AccountErrorCode.emailTaken;
    await pump(tester);
    await tapText(tester, 'New here? Create an account');
    await fillSignUp(tester);
    await tapText(tester, 'Create account');
    expect(find.text('This email already has an account.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Log in'), findsOneWidget);
    expect(find.text('ana@uni.edu'), findsOneWidget);
  });

  testWidgets('reports only while a hidden password is typed', (tester) async {
    await pump(tester);
    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'an');
    expect(typing, isEmpty);

    await tester.tap(find.widgetWithText(TextFormField, 'Password'));
    await tester.pump();
    expect(typing, [true]);

    // Showing the password: no need to cover.
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(typing, [true, false]);
    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    expect(typing, [true, false, true]);

    await tester.tap(find.widgetWithText(TextFormField, 'Email'));
    await tester.pump();
    expect(typing, [true, false, true, false]);

    // Switching forms while in the password: back to "not typing" once
    // another field is focused.
    await tester.tap(find.widgetWithText(TextFormField, 'Password'));
    await tester.pump();
    expect(typing.last, isTrue);
    await tapText(tester, 'New here? Create an account');
    await tester.tap(find.widgetWithText(TextFormField, 'Email'));
    await tester.pump();
    expect(typing.last, isFalse);

    // Create account: the repeat field counts too.
    await tester.tap(find.widgetWithText(TextFormField, 'Confirm password'));
    await tester.pump();
    expect(typing.last, isTrue);
  });

  testWidgets('create account needs a name and matching passwords', (
    tester,
  ) async {
    await pump(tester);
    // Log in asks for neither.
    expect(find.widgetWithText(TextFormField, 'Name'), findsNothing);
    expect(
      find.widgetWithText(TextFormField, 'Confirm password'),
      findsNothing,
    );

    await tapText(tester, 'New here? Create an account');
    await tapText(tester, 'Create account');
    expect(find.text('Enter your name'), findsOneWidget);
    expect(find.text('Repeat your password'), findsOneWidget);

    await fillSignUp(tester, name: '   ', repeat: 'long enouhg');
    await tapText(tester, 'Create account');
    expect(find.text('Enter your name'), findsOneWidget);
    expect(find.text("Passwords don't match"), findsOneWidget);
    expect(accounts.calls, isEmpty);

    await fillSignUp(tester);
    await tapText(tester, 'Create account');
    expect(find.text("Passwords don't match"), findsNothing);
    expect(accounts.calls, ['signUp ana@uni.edu Ana Pop']);
  });

  testWidgets('not remembered: password again, or another account', (
    tester,
  ) async {
    accounts.current = const AccountUser(email: 'ana@uni.edu');
    await pump(tester, lockedEmail: 'ana@uni.edu');
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('ana@uni.edu'), findsOneWidget);
    // The email can't be changed here.
    expect(find.widgetWithText(TextFormField, 'Email'), findsNothing);

    // A wrong password keeps it locked.
    accounts.signInError = AccountErrorCode.invalidCredentials;
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'nope',
    );
    await tapText(tester, 'Log in');
    expect(find.text('Wrong email or password.'), findsOneWidget);
    expect(container.read(unlockedProvider), isFalse);

    accounts.signInError = null;
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'secret',
    );
    await tapText(tester, 'Log in');
    expect(container.read(unlockedProvider), isTrue);
  });

  testWidgets('"Use another account" syncs, asks, then signs out', (
    tester,
  ) async {
    accounts.current = const AccountUser(email: 'ana@uni.edu');
    await pump(tester, lockedEmail: 'ana@uni.edu');
    // Changes that can't be synced would be lost: ask first.
    accounts.unsynced = 2;
    accounts.unsyncedAfterSync = 2;
    await tapText(tester, 'Use another account');
    expect(find.text('Lose 2 unsynced changes?'), findsOneWidget);
    await tapText(tester, 'Cancel');
    expect(accounts.calls, ['sync']);
    expect(accounts.current, isNotNull);

    await tapText(tester, 'Use another account');
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Sign out'),
      ),
    );
    await tester.pumpAndSettle();
    expect(accounts.calls.last, 'signOut');
    expect(accounts.current, isNull);
  });

  testWidgets('narrow window has no overflow', (tester) async {
    await pump(tester);
    tester.view.physicalSize = const Size(320, 700);
    await tester.pumpAndSettle();
    await tapText(tester, 'New here? Create an account');
    expect(tester.takeException(), isNull);
  });
}
