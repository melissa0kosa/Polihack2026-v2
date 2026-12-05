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

  Future<void> pump(WidgetTester tester, {String? lockedEmail}) async {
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
              child: AccountForm(lockedEmail: lockedEmail),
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

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  bool remembered() => container.read(rememberMeProvider).value!;

  testWidgets('sign in, remembered by default', (tester) async {
    await pump(tester);
    expect(find.text('You need an account to use the app.'), findsOneWidget);
    await fill(tester, ' ana@uni.edu ', 'secret');
    await tapText(tester, 'Sign in');
    expect(accounts.calls, ['signIn ana@uni.edu']);
    expect(accounts.current?.email, 'ana@uni.edu');
    expect(remembered(), isTrue);
    expect(container.read(unlockedProvider), isTrue);
  });

  testWidgets('unticking "Remember me" is saved', (tester) async {
    await pump(tester);
    await fill(tester, 'ana@uni.edu', 'secret');
    await tapText(tester, 'Remember me');
    await tapText(tester, 'Sign in');
    expect(remembered(), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(RememberMe.key), isFalse);
  });

  testWidgets('checks the email and password first', (tester) async {
    await pump(tester);
    await tapText(tester, 'Sign in');
    expect(find.text('Enter your email'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);

    await fill(tester, 'not-an-email', 'x');
    await tapText(tester, 'Sign in');
    expect(find.text('This email address is not valid'), findsOneWidget);
    expect(accounts.calls, isEmpty);
  });

  testWidgets('wrong password shows the reason', (tester) async {
    accounts.signInError = AccountErrorCode.invalidCredentials;
    await pump(tester);
    await fill(tester, 'ana@uni.edu', 'nope');
    await tapText(tester, 'Sign in');
    expect(find.text('Wrong email or password.'), findsOneWidget);
    expect(accounts.current, isNull);
  });

  testWidgets('create account → 6-digit code → signed in', (tester) async {
    await pump(tester);
    await tapText(tester, 'New here? Create an account');
    expect(find.text('Create your account'), findsOneWidget);
    await fill(tester, 'ana@uni.edu', 'short');
    await tapText(tester, 'Create account');
    expect(find.text('Use at least 8 characters'), findsOneWidget);

    await fill(tester, 'ana@uni.edu', 'long enough');
    await tapText(tester, 'Create account');
    expect(accounts.calls, ['signUp ana@uni.edu']);
    expect(find.text('Check your email'), findsOneWidget);
    expect(find.textContaining('ana@uni.edu'), findsOneWidget);

    // Only digits, at most 6.
    await tester.enterText(find.byType(TextField), '12a3');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '123',
    );
    await tapText(tester, 'Confirm');
    expect(find.text('Type the 6-digit code from the email.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '999999');
    await tapText(tester, 'Confirm');
    expect(find.textContaining('Wrong or expired code'), findsOneWidget);
    expect(accounts.current, isNull);

    await tapText(tester, 'Send a new code');
    expect(accounts.calls.last, 'resend ana@uni.edu');
    expect(find.text('New code sent. Check your inbox.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '123456');
    await tapText(tester, 'Confirm');
    expect(accounts.calls.last, 'confirm ana@uni.edu 123456');
    expect(accounts.current?.email, 'ana@uni.edu');
  });

  testWidgets('"Change email" goes back to the form', (tester) async {
    await pump(tester);
    await tapText(tester, 'New here? Create an account');
    await fill(tester, 'ana@uni.edu', 'long enough');
    await tapText(tester, 'Create account');
    await tapText(tester, 'Change email');
    expect(find.text('Create your account'), findsOneWidget);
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
    await tapText(tester, 'Sign in');
    expect(find.text('Wrong email or password.'), findsOneWidget);
    expect(container.read(unlockedProvider), isFalse);

    accounts.signInError = null;
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'secret',
    );
    await tapText(tester, 'Sign in');
    expect(container.read(unlockedProvider), isTrue);
  });

  testWidgets('"Use another account" syncs, asks, then signs out', (
    tester,
  ) async {
    accounts.current = const AccountUser(email: 'ana@uni.edu');
    await pump(tester, lockedEmail: 'ana@uni.edu');
    await tapText(tester, 'Use another account');
    expect(find.text('Sign out ana@uni.edu?'), findsOneWidget);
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
