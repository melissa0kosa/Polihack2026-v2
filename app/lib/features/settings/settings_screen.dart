import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../app/theme_mode.dart';
import '../account/widgets/account_section.dart';
import '../courses/widgets/state_views.dart';
import 'widgets/reminder_section.dart';
import 'widgets/settings_group.dart';
import 'widgets/study_preferences_section.dart';
import 'widgets/sync_section.dart';
import 'widgets/upload_files_switch.dart';

/// Settings. `?section=profile` or `?section=preferences` scrolls to that
/// group (the sidebar profile menu, #299).
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _sections = {'profile': GlobalKey(), 'preferences': GlobalKey()};
  String? _shown;

  /// The `section` query parameter; null outside a router (tests).
  String? _section() {
    try {
      return GoRouterState.of(context).uri.queryParameters['section'];
    } on GoError {
      return null;
    }
  }

  void _scrollTo(String? section) {
    if (section == _shown) return;
    _shown = section;
    final key = _sections[section];
    if (key == null) return;
    void scroll() {
      final target = key.currentContext;
      if (target == null || !target.mounted) return;
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }

    // Again once the sections above have loaded and changed height.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scroll();
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        if (mounted && _shown == section) scroll();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    _scrollTo(_section());
    final mode = ref.watch(themeModeProvider);
    final prefs = ref.watch(userPrefsProvider);
    final notifier = ref.read(userPrefsProvider.notifier);
    void update(UserPrefs Function(UserPrefs) change) =>
        notifier.update(change);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: MaxWidth(
        width: 760,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // One column, so every group is built and a section can be
            // scrolled to.
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsGroup(
                  key: _sections['profile'],
                  title: 'Profile',
                  children: const [AccountSection()],
                ),
                SettingsGroup(
                  title: 'Appearance',
                  children: [
                    SettingsRow(
                      label: 'Theme',
                      control: SegmentedButton<ThemeMode>(
                        segments: const [
                          ButtonSegment(
                            value: ThemeMode.system,
                            label: Text('System'),
                            icon: Icon(Icons.brightness_auto),
                          ),
                          ButtonSegment(
                            value: ThemeMode.light,
                            label: Text('Light'),
                            icon: Icon(Icons.light_mode),
                          ),
                          ButtonSegment(
                            value: ThemeMode.dark,
                            label: Text('Dark'),
                            icon: Icon(Icons.dark_mode),
                          ),
                        ],
                        selected: {mode},
                        onSelectionChanged: (selection) => ref
                            .read(themeModeProvider.notifier)
                            .set(selection.single),
                      ),
                    ),
                  ],
                ),
                SettingsGroup(
                  title: 'Reading',
                  subtitle:
                      'Spacing often helps more than a special font. Check the '
                      'preview.',
                  children: [
                    const _Preview(),
                    const SizedBox(height: 16),
                    Text('Font', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    RadioGroup<ReadingFont>(
                      groupValue: prefs.font,
                      onChanged: (f) => update((p) => p.copyWith(font: f)),
                      child: const Column(
                        children: [
                          _FontOption(
                            font: ReadingFont.standard,
                            description: 'The system font.',
                          ),
                          _FontOption(
                            font: ReadingFont.atkinson,
                            description:
                                'Recommended. Easy to tell letters apart '
                                '(I l 1, O 0, b d).',
                          ),
                          _FontOption(
                            font: ReadingFont.openDyslexic,
                            description:
                                'Heavier letter bottoms. Some readers with '
                                'dyslexia find it easier.',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    SettingsRow(
                      label: 'Text size',
                      control: SegmentedButton<TextSize>(
                        showSelectedIcon: false,
                        segments: [
                          for (final s in TextSize.values)
                            ButtonSegment(value: s, label: Text(s.label)),
                        ],
                        selected: {prefs.textSize},
                        onSelectionChanged: (s) =>
                            update((p) => p.copyWith(textSize: s.single)),
                      ),
                    ),
                    SettingsRow(
                      label: 'Line spacing',
                      control: SegmentedButton<LineSpacing>(
                        showSelectedIcon: false,
                        segments: [
                          for (final s in LineSpacing.values)
                            ButtonSegment(value: s, label: Text(s.label)),
                        ],
                        selected: {prefs.lineSpacing},
                        onSelectionChanged: (s) =>
                            update((p) => p.copyWith(lineSpacing: s.single)),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Wider letter spacing'),
                      subtitle: const Text('More space between letters.'),
                      value: prefs.wideLetterSpacing,
                      onChanged: (v) =>
                          update((p) => p.copyWith(wideLetterSpacing: v)),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Reduce motion'),
                      subtitle: const Text('No card flips or page animations.'),
                      value: prefs.reduceMotion,
                      onChanged: (v) =>
                          update((p) => p.copyWith(reduceMotion: v)),
                    ),
                  ],
                ),
                SettingsGroup(
                  key: _sections['preferences'],
                  title: 'Study plan',
                  children: [
                    const StudyPreferencesSection(),
                    const Divider(height: 24),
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
                        onSelectionChanged: (s) =>
                            update((p) => p.copyWith(sessionMinutes: s.single)),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: prefs == const UserPrefs()
                            ? null
                            : notifier.reset,
                        icon: const Icon(Icons.restart_alt),
                        label: const Text('Reset reading and study settings'),
                      ),
                    ),
                  ],
                ),
                SettingsGroup(
                  title: 'Sync',
                  children: [const SyncStatus(), const UploadFilesSwitch()],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FontOption extends StatelessWidget {
  const _FontOption({required this.font, required this.description});

  final ReadingFont font;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return RadioListTile<ReadingFont>(
      value: font,
      contentPadding: EdgeInsets.zero,
      // Each option is shown in its own font.
      title: Text(
        font.label,
        style: theme.textTheme.bodyLarge?.copyWith(
          fontFamily:
              font.family ?? DefaultTextStyle.of(context).style.fontFamily,
          fontSize: font == ReadingFont.openDyslexic ? 14 : 16,
        ),
      ),
      subtitle: Text(description, style: theme.textTheme.bodySmall),
    );
  }
}

/// Sample study text in the current reading settings.
class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Preview', style: theme.textTheme.labelMedium),
          const SizedBox(height: 8),
          Text('Binary heaps', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'A binary heap is a complete binary tree where each parent is '
            'smaller than or equal to its children. Inserting and removing '
            'the minimum both take O(log n) time.',
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}
