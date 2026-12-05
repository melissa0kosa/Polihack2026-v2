import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/features/account/data/account_providers.dart';
import 'package:study_app/features/account/data/account_service.dart';
import 'package:study_app/features/account/widgets/account_section.dart';

class FakeAccounts implements AccountService {
  final _user = StreamController<AccountUser?>.broadcast();
  AccountUser? current;
  bool mustConfirm = true;
  AccountErrorCode? signInError;
  int unsynced = 0;
  int unsyncedAfterSync = 0;
  final calls = <String>[];

  void _set(AccountUser? u) {
    current = u;
    _user.add(u);
  }

  @override
  bool get isAvailable => true;

  @override
  Stream<AccountUser?> watchUser() async* {
    yield current;
    yield* _user.stream;
  }

  @override
  Future<void> signIn({required String email, required String password}) async {
    calls.add('signIn $email');
    if (signInError case final e?) throw AccountException(e);
    _set(AccountUser(email: email));
  }

  @override
  Future<bool> signUp({required String email, required String password}) async {
    calls.add('signUp $email');
    if (!mustConfirm) _set(AccountUser(email: email));
    return mustConfirm;
  }

  /// The code [confirmSignUp] accepts.
  String validCode = '123456';

  @override
  Future<void> confirmSignUp({
    required String email,
    required String code,
  }) async {
    calls.add('confirm $email $code');
    if (code != validCode) {
      throw const AccountException(AccountErrorCode.invalidCode);
    }
    _set(AccountUser(email: email));
  }

  @override
  Future<void> resendConfirmation(String email) async =>
      calls.add('resend $email');

  @override
  Future<int> unsyncedChanges() async => unsynced;

  @override
  Future<void> syncNow() async {
    calls.add('sync');
    unsynced = unsyncedAfterSync;
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    _set(null);
  }
}

void main() {
  late FakeAccounts accounts;

  setUp(() => accounts = FakeAccounts());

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

  Future<void> fill(WidgetTester tester, String email, String password) async {
    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), email);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      password,
    );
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

  testWidgets('sign in shows the email and sign out', (tester) async {
    await pump(tester);
    await fill(tester, ' ana@uni.edu ', 'secret');
    await tapText(tester, 'Sign in');
    expect(accounts.calls, ['signIn ana@uni.edu']);
    expect(find.text('ana@uni.edu'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);
  });

  testWidgets('form checks the email and password first', (tester) async {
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
    expect(find.text('Sign out'), findsNothing);
  });

  testWidgets('create account → the code from the email signs in (#196)', (
    tester,
  ) async {
    await pump(tester);
    await tapText(tester, 'New here? Create an account');
    await fill(tester, 'ana@uni.edu', 'short');
    await tapText(tester, 'Create account');
    expect(find.text('Use at least 8 characters'), findsOneWidget);

    await fill(tester, 'ana@uni.edu', 'long enough');
    await tapText(tester, 'Create account');
    expect(accounts.calls, ['signUp ana@uni.edu']);
    expect(find.text('Confirm your email'), findsOneWidget);
    expect(find.textContaining('ana@uni.edu'), findsOneWidget);
    expect(find.text('Sign out'), findsNothing, reason: 'not signed in yet');

    await tapText(tester, 'Send a new code');
    expect(accounts.calls.last, 'resend ana@uni.edu');
    expect(find.text('New code sent. Check your inbox.'), findsOneWidget);

    // Empty and malformed codes never reach the server.
    await tapText(tester, 'Confirm');
    expect(find.text('Enter the code from the email'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Code'), '12ab');
    await tapText(tester, 'Confirm');
    expect(find.text('The code is the 6 digits in the email'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Code'),
      '000000',
    );
    await tapText(tester, 'Confirm');
    expect(find.textContaining('wrong or has expired'), findsOneWidget);
    expect(find.text('Sign out'), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Code'),
      ' 123456 ',
    );
    await tapText(tester, 'Confirm');
    expect(accounts.calls.last, 'confirm ana@uni.edu 123456');
    expect(find.text('Sign out'), findsOneWidget);
  });

  testWidgets('signing in before confirming asks for the code (#196)', (
    tester,
  ) async {
    accounts.signInError = AccountErrorCode.emailNotConfirmed;
    await pump(tester);
    await fill(tester, 'ana@uni.edu', 'long enough');
    await tapText(tester, 'Sign in');
    expect(find.text('Confirm your email'), findsOneWidget);
    expect(find.textContaining('enter the code'), findsOneWidget);
    expect(find.text('Sign out'), findsNothing);

    await tapText(tester, 'Back to sign in');
    expect(find.text('Sign in'), findsOneWidget);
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
    expect(find.text('Sign in'), findsOneWidget);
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
}
