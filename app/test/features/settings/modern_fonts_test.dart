import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/app/theme_mode.dart';

void main() {
  test('default: Inter body, Plus Jakarta Sans headings, centred cards', () {
    final t = AppTheme.build(Brightness.light);
    expect(const UserPrefs().font, ReadingFont.standard);
    expect(t.textTheme.bodyMedium?.fontFamily, 'Inter');
    expect(t.textTheme.headlineMedium?.fontFamily, 'Plus Jakarta Sans');
    expect(t.extension<AppPalette>()?.leftAlignReading, isFalse);
  });

  test('settings saved before Inter existed get Inter', () {
    expect(UserPrefs.fromJson({'font': 'standard'}).font.family, 'Inter');
  });

  test('System uses the platform font; OpenDyslexic everywhere', () {
    final system = AppTheme.build(
      Brightness.light,
      prefs: const UserPrefs(font: ReadingFont.system),
    );
    expect(system.textTheme.bodyMedium?.fontFamily, isNot('Inter'));
    final dyslexic = AppTheme.build(
      Brightness.light,
      prefs: const UserPrefs(font: ReadingFont.openDyslexic),
    );
    expect(dyslexic.textTheme.headlineMedium?.fontFamily, 'OpenDyslexic');
  });
}
