import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme_mode.dart';
import '../shell/page_width.dart';
import 'widgets/reminder_section.dart';
import 'widgets/settings_group.dart';
import 'widgets/study_preferences_section.dart';

/// Preferences: how your study plan is made, the daily reminder and the
/// quick session's length (profile menu).
class PreferencesScreen extends ConsumerWidget {
  const PreferencesScreen({super.key});

  static const path = '/settings/preferences';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(userPrefsProvider);
    final notifier = ref.read(userPrefsProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: const Text('Preferences')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          PageFrame(
            kind: PageKind.form,
            child: FormColumns(
              left: const [
                SettingsGroup(
                  title: 'Study plan',
                  children: [StudyPreferencesSection()],
                ),
              ],
              right: [
                SettingsGroup(
                  title: 'Reminders and sessions',
                  children: [
                    const ReminderSection(),
                    const Divider(height: 24),
                    SettingsRow(
                      label: 'Quick session on Today',
                      control: SegmentedButton<int>(
                        showSelectedIcon: false,
                        segments: [
                          for (final m in UserPrefs.sessionLengths)
                            ButtonSegment(value: m, label: Text('$m min')),
                        ],
                        selected: {prefs.sessionMinutes},
                        onSelectionChanged: (s) => notifier.update(
                          (p) => p.copyWith(sessionMinutes: s.single),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
