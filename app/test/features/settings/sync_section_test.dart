import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/features/account/data/account_providers.dart';
import 'package:study_app/features/account/data/account_service.dart';
import 'package:study_app/features/settings/widgets/sync_section.dart';

import '../account/fake_accounts.dart';

/// Sync fails until [failSync] is turned off.
class _FailingSync extends FakeAccounts {
  bool failSync = true;
  bool failCount = false;

  @override
  Future<void> syncNow() async {
    if (failSync) throw Exception('offline');
    await super.syncNow();
  }

  @override
  Future<int> unsyncedChanges() async {
    if (failCount) throw Exception('db');
    return super.unsyncedChanges();
  }
}

void main() {
  late _FailingSync accounts;

  setUp(() {
    accounts = _FailingSync()
      ..current = const AccountUser(email: 'a@example.com')
      ..failSync = false;
  });

  Future<void> pump(
    WidgetTester tester, {
    AccountService? service,
    Size size = const Size(800, 400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountServiceProvider.overrideWithValue(service ?? accounts),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Padding(padding: EdgeInsets.all(16), child: SyncStatus()),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('all saved', (tester) async {
    await pump(tester);
    expect(find.text('All changes saved'), findsOneWidget);
  });

  testWidgets('changes waiting, then Sync now saves them', (tester) async {
    accounts
      ..unsynced = 3
      ..unsyncedAfterSync = 0;
    await pump(tester);
    expect(find.text('3 changes waiting to sync'), findsOneWidget);

    await tester.tap(find.text('Sync now'));
    await tester.pump();
    await tester.pump();
    expect(accounts.calls, contains('sync'));
    expect(find.text('All changes saved'), findsOneWidget);
  });

  testWidgets('one change: singular', (tester) async {
    accounts.unsynced = 1;
    await pump(tester);
    expect(find.text('1 change waiting to sync'), findsOneWidget);
  });

  testWidgets('a failed sync says so and keeps the count', (tester) async {
    accounts
      ..unsynced = 2
      ..failSync = true;
    await pump(tester);
    await tester.tap(find.text('Sync now'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Could not sync. Check your connection.'), findsOneWidget);
    expect(find.text('2 changes waiting to sync'), findsOneWidget);
  });

  testWidgets('count unreadable', (tester) async {
    accounts.failCount = true;
    await pump(tester);
    expect(find.text('Could not check sync'), findsOneWidget);
  });

  testWidgets('signed out or local-only: not syncing, no button', (
    tester,
  ) async {
    accounts.current = null;
    await pump(tester);
    expect(find.text('Not syncing'), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);

    await pump(tester, service: const UnavailableAccountService());
    expect(find.text('Not syncing'), findsOneWidget);
  });

  testWidgets('checks again on a timer', (tester) async {
    await pump(tester);
    expect(find.text('All changes saved'), findsOneWidget);
    accounts.unsynced = 4;
    await tester.pump(const Duration(seconds: 31));
    await tester.pump();
    expect(find.text('4 changes waiting to sync'), findsOneWidget);
  });

  testWidgets('narrow window: no overflow', (tester) async {
    accounts.unsynced = 12345;
    await pump(tester, size: const Size(320, 400));
    expect(tester.takeException(), isNull);
  });
}
