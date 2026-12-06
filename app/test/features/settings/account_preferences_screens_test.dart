import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/features/account/data/account_providers.dart';
import 'package:study_app/features/account/data/account_service.dart';
import 'package:study_app/features/settings/account_screen.dart';
import 'package:study_app/features/settings/preferences_screen.dart';

import '../account/fake_accounts.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(WidgetTester tester, Widget screen, {Size? size}) async {
    tester.view.physicalSize = size ?? const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final accounts = FakeAccounts()
      ..current = const AccountUser(email: 'ana.pop@student.ro', name: 'Ana');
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
          accountServiceProvider.overrideWithValue(accounts),
        ],
        child: MaterialApp(home: screen),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('Account: profile and sync, nothing else', (tester) async {
    await pump(tester, const AccountScreen());
    expect(find.widgetWithText(AppBar, 'Account'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('Sync'), findsOneWidget);
    expect(find.text('Upload lecture files to the cloud'), findsOneWidget);
    expect(find.text('Reading'), findsNothing);
    expect(find.text('Study plan'), findsNothing);
  });

  testWidgets('Preferences: study plan, reminder, session length', (
    tester,
  ) async {
    await pump(tester, const PreferencesScreen());
    expect(find.widgetWithText(AppBar, 'Preferences'), findsOneWidget);
    expect(find.text('Study plan'), findsOneWidget);
    expect(find.text('Reminders and sessions'), findsOneWidget);
    expect(find.text('Quick session on Today'), findsOneWidget);
    expect(find.text('Profile'), findsNothing);
    expect(find.text('Reading'), findsNothing);

    await tester.ensureVisible(find.text('90 min'));
    await tester.pump();
    await tester.tap(find.text('90 min'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    final session = tester.widget<SegmentedButton<int>>(
      find.ancestor(
        of: find.text('90 min'),
        matching: find.byType(SegmentedButton<int>),
      ),
    );
    expect(session.selected, {90});
  });

  for (final (name, screen) in [
    ('Account', const AccountScreen()),
    ('Preferences', const PreferencesScreen()),
  ]) {
    testWidgets('$name: no overflow at 320 px', (tester) async {
      await pump(tester, screen, size: const Size(320, 800));
      expect(tester.takeException(), isNull);
    });
  }
}
