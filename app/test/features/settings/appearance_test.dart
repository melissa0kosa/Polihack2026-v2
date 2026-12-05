import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/app/theme_mode.dart';

void main() {
  group('UserPrefs', () {
    test('round-trips through JSON', () {
      const prefs = UserPrefs(
        font: ReadingFont.openDyslexic,
        textSize: TextSize.large,
        lineSpacing: LineSpacing.relaxed,
        wideLetterSpacing: true,
        reduceMotion: true,
        sessionMinutes: 90,
      );
      expect(UserPrefs.fromJson(prefs.toJson()), prefs);
    });

    test('unknown or broken values fall back to the defaults', () {
      final prefs = UserPrefs.fromJson({
        'palette': 'neon',
        'font': 42,
        'text_size': null,
        'session_minutes': 33,
        'reduce_motion': 'yes',
      });
      expect(prefs, const UserPrefs());
    });

    test('the notifier updates and resets', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(userPrefsProvider.notifier);

      notifier.update((p) => p.copyWith(font: ReadingFont.atkinson));
      expect(container.read(userPrefsProvider).font, ReadingFont.atkinson);

      notifier.reset();
      expect(container.read(userPrefsProvider), const UserPrefs());
    });
  });

  group('AppTheme', () {
    test('neutral palette: cream and slate, no pure black or white', () {
      final light = AppTheme.build(Brightness.light);
      final dark = AppTheme.build(Brightness.dark);
      expect(light.scaffoldBackgroundColor, AppPalette.light.background);
      expect(dark.scaffoldBackgroundColor, AppPalette.dark.background);
      for (final c in [
        light.colorScheme.onSurface,
        light.colorScheme.surface,
        dark.colorScheme.onSurface,
        dark.colorScheme.surface,
      ]) {
        expect(c, isNot(const Color(0xFF000000)));
        expect(c, isNot(const Color(0xFFFFFFFF)));
      }
    });

    test('one palette: light and dark only', () {
      for (final b in Brightness.values) {
        final theme = AppTheme.build(b);
        final p = b == Brightness.dark ? AppPalette.dark : AppPalette.light;
        expect(theme.scaffoldBackgroundColor, p.background);
        expect(theme.colorScheme.primary, p.accent);
        expect(theme.brightness, b);
      }
    });

    test('a saved Blue or Rose choice is ignored', () {
      final prefs = UserPrefs.fromJson({'palette': 'rose', 'font': 'atkinson'});
      expect(prefs, const UserPrefs(font: ReadingFont.atkinson));
    });

    test('reading font, spacing and motion', () {
      final plain = AppTheme.build(Brightness.light);
      expect(plain.textTheme.bodyMedium?.fontFamily, isNot('OpenDyslexic'));
      expect(plain.extension<AppPalette>()?.leftAlignReading, isFalse);

      final reading = AppTheme.build(
        Brightness.light,
        prefs: const UserPrefs(
          font: ReadingFont.openDyslexic,
          lineSpacing: LineSpacing.relaxed,
          wideLetterSpacing: true,
          reduceMotion: true,
        ),
      );
      final body = reading.textTheme.bodyMedium!;
      expect(body.fontFamily, 'OpenDyslexic');
      expect(body.height, LineSpacing.relaxed.height);
      expect(body.letterSpacing, greaterThan(0.5));
      // OpenDyslexic runs large, so it is scaled down.
      expect(body.fontSize, lessThan(plain.textTheme.bodyMedium!.fontSize!));
      expect(reading.extension<AppPalette>()?.leftAlignReading, isTrue);
      expect(
        reading.pageTransitionsTheme.builders.values.every(
          (b) => b.runtimeType.toString() == '_NoTransitionsBuilder',
        ),
        isTrue,
      );
    });
  });
}
