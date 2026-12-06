import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/moodle/moodle_account.dart';
import 'package:study_app/features/account/data/account_providers.dart';
import 'package:study_app/features/account/data/account_service.dart';
import 'package:study_app/features/account/data/remember_me.dart';
import 'package:study_app/features/shell/app_shell.dart';
import 'package:study_app/features/welcome/brand.dart';
import 'package:study_app/features/welcome/data/auth_gate.dart';

import '../account/fake_accounts.dart';

void main() {
  late FakeAccounts accounts;

  setUp(() {
    accounts = FakeAccounts();
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    bool showStartScreen = false,
    AccountService? service,
    String initialLocation = '/today',
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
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
          moodleTokenStoreProvider.overrideWithValue(
            InMemoryMoodleTokenStore(),
          ),
          accountServiceProvider.overrideWithValue(service ?? accounts),
        ],
        child: StudyApp(
          initialLocation: initialLocation,
          showStartScreen: showStartScreen,
        ),
      ),
    );
  }

  Finder title(String text) =>
      find.descendant(of: find.byType(AppBar), matching: find.text(text));

  testWidgets('start screen, then sign in, then the app', (tester) async {
    await pumpApp(tester, showStartScreen: true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(Brand.name), findsOneWidget);
    expect(find.text(Brand.slogan), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    // After the start screen: sign in first, the app is not reachable.
    await tester.pump(StudyApp.startScreenTime);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Log in'), findsOneWidget);
    expect(find.byType(FloatingNavPanel), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'ana@uni.edu',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'secret',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await tester.pumpAndSettle();
    expect(title('Today'), findsOneWidget);
    expect(find.byType(FloatingNavPanel), findsOneWidget);
  });

  testWidgets('login page: the app fonts, the Sparq name in Fredoka (#375)', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();
    final logIn = find.widgetWithText(FilledButton, 'Log in');
    expect(logIn, findsOneWidget);

    String? familyOf(Finder text) =>
        tester.renderObject<RenderParagraph>(text).text.style?.fontFamily;

    final appTheme = Theme.of(tester.element(logIn));
    expect(
      familyOf(find.descendant(of: logIn, matching: find.text('Log in'))),
      appTheme.textTheme.labelLarge?.fontFamily,
    );
    for (final text in [
      find.descendant(of: logIn, matching: find.text('Log in')),
      find.text('Email'),
    ]) {
      expect(familyOf(text.first), isNot(Brand.font));
    }
    expect(familyOf(find.text(Brand.name).first), Brand.font);
  });

  testWidgets('remembered account opens straight into the app', (tester) async {
    accounts.current = const AccountUser(email: 'ana@uni.edu');
    await pumpApp(tester, initialLocation: '/plan');
    await tester.pumpAndSettle();
    // The address asked for at launch is kept.
    expect(title('Study plan'), findsOneWidget);
  });

  testWidgets('not remembered: password again before the app opens', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({RememberMe.key: false});
    accounts.current = const AccountUser(email: 'ana@uni.edu');
    await pumpApp(tester);
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('ana@uni.edu'), findsOneWidget);
    expect(find.byType(FloatingNavPanel), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'secret',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await tester.pumpAndSettle();
    expect(title('Today'), findsOneWidget);
  });

  testWidgets('signing out on Account goes back to sign in', (tester) async {
    accounts.current = const AccountUser(email: 'ana@uni.edu');
    await pumpApp(tester, initialLocation: '/settings/account');
    await tester.pumpAndSettle();
    final signOut = find.widgetWithText(OutlinedButton, 'Sign out');
    await tester.scrollUntilVisible(
      signOut,
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(signOut);
    await tester.pumpAndSettle();
    await tester.tap(signOut);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Sign out'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Log in'), findsOneWidget);
    expect(find.byType(FloatingNavPanel), findsNothing);
  });

  testWidgets('local-only build (no accounts) opens without signing in', (
    tester,
  ) async {
    await pumpApp(tester, service: const UnavailableAccountService());
    await tester.pumpAndSettle();
    expect(title('Today'), findsOneWidget);
  });

  testWidgets('small window: welcome screen stacks without overflow', (
    tester,
  ) async {
    await pumpApp(tester);
    tester.view.physicalSize = const Size(360, 720);
    await tester.pumpAndSettle();
    expect(find.text(Brand.name), findsOneWidget);
    expect(find.text('Log in'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  test('gate: checking until the account is known', () async {
    final container = ProviderContainer(
      overrides: [accountServiceProvider.overrideWithValue(accounts)],
    );
    addTearDown(container.dispose);
    expect(container.read(authGateProvider), AuthGate.checking);
  });
}
