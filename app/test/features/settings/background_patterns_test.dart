import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/app/theme_mode.dart';
import 'package:study_app/features/shell/study_pattern.dart';

int painters(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .where((c) => c.painter is PatternPainter)
    .length;

// Settles, so MaterialApp's theme animation from the previous prefs ends.
Future<void> pumpWith(WidgetTester tester, UserPrefs prefs) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(Brightness.light, prefs: prefs),
      home: const Scaffold(
        body: SizedBox(
          width: 400,
          height: 300,
          child: PatternLayer(pattern: StudyPattern.grid),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('UserPrefs.showPatterns', () {
    test('on by default, and for settings saved before it existed', () {
      expect(const UserPrefs().showPatterns, isTrue);
      expect(
        UserPrefs.fromJson(const {'font': 'standard'}).showPatterns,
        isTrue,
      );
    });

    test('the setting turns them off, and is saved', () {
      const off = UserPrefs(backgroundPatterns: false);
      expect(off.showPatterns, isFalse);
      expect(UserPrefs.fromJson(off.toJson()), off);
    });

    test('off at the largest text size and with OpenDyslexic', () {
      expect(
        const UserPrefs(textSize: TextSize.extraLarge).showPatterns,
        isFalse,
      );
      expect(
        const UserPrefs(font: ReadingFont.openDyslexic).showPatterns,
        isFalse,
      );
      expect(const UserPrefs(textSize: TextSize.large).showPatterns, isTrue);
    });
  });

  testWidgets('a pattern is drawn only when patterns are on', (tester) async {
    await pumpWith(tester, const UserPrefs());
    expect(painters(tester), 1);

    for (final prefs in const [
      UserPrefs(backgroundPatterns: false),
      UserPrefs(textSize: TextSize.extraLarge),
      UserPrefs(font: ReadingFont.openDyslexic),
    ]) {
      await pumpWith(tester, prefs);
      expect(painters(tester), 0, reason: '$prefs');
    }
  });

  for (final (brightness, max) in [
    (Brightness.light, 0.06),
    (Brightness.dark, 0.08),
  ]) {
    testWidgets('$brightness patterns: a few percent of the ink', (
      tester,
    ) async {
      late Color colour;
      final theme = AppTheme.build(brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (context) {
              colour = patternColor(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(colour.a, inInclusiveRange(0.03, max));
      expect(colour.withValues(alpha: 1), theme.extension<AppPalette>()!.ink);
    });
  }
}
