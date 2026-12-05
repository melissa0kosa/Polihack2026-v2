import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/notifications/reminder_settings.dart';
import 'package:study_app/features/settings/widgets/reminder_section.dart';

class FailingStore extends ReminderSettingsStore {
  @override
  Future<ReminderSettings> load() async => const ReminderSettings();

  @override
  Future<void> save(ReminderSettings settings) async =>
      throw const FileSystemException('read-only');
}

void main() {
  late Directory dir;
  late ReminderSettingsStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('reminders_test');
    store = ReminderSettingsStore(directory: () async => dir);
  });
  tearDown(() async {
    await store.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> pump(WidgetTester tester, {ReminderSettingsStore? with_}) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          reminderSettingsStoreProvider.overrideWithValue(with_ ?? store),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: ReminderSection(),
            ),
          ),
        ),
      ),
    );
    await drain(tester);
  }

  testWidgets('on by default at 18:00', (tester) async {
    await pump(tester);
    expect(find.textContaining('At 18:00'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(find.widgetWithText(OutlinedButton, '18:00'), findsOneWidget);
  });

  testWidgets('turning it off is saved and disables the time', (tester) async {
    await pump(tester);
    await tester.tap(find.byType(Switch));
    await drain(tester);
    expect(find.textContaining('Off.'), findsOneWidget);
    expect(
      tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
      isNull,
    );
    final saved = await tester.runAsync(
      () => ReminderSettingsStore(directory: () async => dir).load(),
    );
    expect(saved!.enabled, isFalse);
  });

  testWidgets('picking a time saves it', (tester) async {
    await pump(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, '18:00'));
    await tester.pumpAndSettle();
    // Type the time instead of dragging the dial.
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '07');
    await tester.enterText(fields.at(1), '30');
    await tester.tap(find.text('OK'));
    await drain(tester);
    expect(find.widgetWithText(OutlinedButton, '07:30'), findsOneWidget);
    expect(find.textContaining('At 07:30'), findsOneWidget);
    final saved = await tester.runAsync(
      () => ReminderSettingsStore(directory: () async => dir).load(),
    );
    expect((saved!.hour, saved.minute), (7, 30));
  });

  testWidgets('cancelling the picker changes nothing', (tester) async {
    await pump(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, '18:00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await drain(tester);
    expect(find.widgetWithText(OutlinedButton, '18:00'), findsOneWidget);
  });

  testWidgets('a failed save says so', (tester) async {
    final failing = FailingStore();
    addTearDown(failing.dispose);
    await pump(tester, with_: failing);
    await tester.tap(find.byType(Switch));
    await drain(tester);
    expect(find.text('Could not save the reminder setting.'), findsOneWidget);
  });
}

/// File work needs real time between frames.
Future<void> drain(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}
