// Opens the main screens with the app's real bundled fonts (#369).
//
// Widget tests normally draw text in a test font, which hides overflows that
// the real fonts cause. This loads every font in the bundle's FontManifest,
// so the theme's own fonts (and any it switches to later) are measured for
// real, then fails on any overflow at small, medium and full-screen sizes,
// at normal and large text.
import 'dart:convert';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/moodle/moodle_account.dart';

/// Registers every font family the app bundles, so text uses its real
/// shapes and widths instead of the test font.
Future<void> loadBundledFonts() async {
  final manifest =
      json.decode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(entry['family'] as String);
    for (final font in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

Future<void> pumpScreen(
  WidgetTester tester, {
  required String location,
  required Size size,
  required double textScale,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
      ],
      child: StudyApp(initialLocation: location),
    ),
  );
  await tester.pumpAndSettle();
}

/// The main screens a student reaches from the panel and the profile menu.
const screens = [
  '/today',
  '/courses',
  '/courses/start',
  '/plan',
  '/sources',
  '/settings',
  '/settings/account',
  '/settings/preferences',
  '/settings/subscriptions',
  '/settings/usage',
];

const sizes = {
  'small': Size(360, 740),
  'medium': Size(800, 600),
  'full screen': Size(1920, 1080),
};

/// Known overflows, each with the issue that fixes it: the test is skipped
/// until then. Remove the entry when the issue is fixed.
final knownOverflows = <(String, String, double), String>{};

void main() {
  setUpAll(loadBundledFonts);

  for (final location in screens) {
    for (final MapEntry(key: name, value: size) in sizes.entries) {
      for (final textScale in [1.0, 1.3]) {
        testWidgets('$location, $name, text ×$textScale: no overflow with '
            'the real fonts', (tester) async {
          await pumpScreen(
            tester,
            location: location,
            size: size,
            textScale: textScale,
          );
          expect(tester.takeException(), isNull);
          expect(find.text('Page not found'), findsNothing);
        }, skip: knownOverflows.containsKey((location, name, textScale)));
      }
    }
  }
}
