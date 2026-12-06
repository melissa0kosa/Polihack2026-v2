import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../app/theme_mode.dart';
import '../shell/page_width.dart';
import 'account_screen.dart';
import 'preferences_screen.dart';
import 'subscriptions_screen.dart';
import 'widgets/settings_group.dart';
import '../../app/theme_soft.dart';

/// Settings: how the app looks and reads. Account, Preferences and
/// Subscription have their own pages, linked at the top (#327).
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    final prefs = ref.watch(userPrefsProvider);
    final notifier = ref.read(userPrefsProvider.notifier);
    void update(UserPrefs Function(UserPrefs) change) =>
        notifier.update(change);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          PageFrame(
            kind: PageKind.form,
            // Wide windows: the page links and the theme beside the reading
            // settings (#366).
            child: FormColumns(
              left: [
                const _Pages(),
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
              ],
              right: [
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
                            description: 'Modern and clear. The default.',
                          ),
                          _FontOption(
                            font: ReadingFont.atkinson,
                            description:
                                'Easy to tell letters apart '
                                '(I l 1, O 0, b d).',
                          ),
                          _FontOption(
                            font: ReadingFont.system,
                            description: "Your computer's own font.",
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
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Background patterns'),
                      subtitle: Text(
                        prefs.backgroundPatterns && !prefs.showPatterns
                            ? 'Off with XL text or OpenDyslexic.'
                            : 'Quiet patterns on empty areas.',
                      ),
                      value: prefs.backgroundPatterns,
                      onChanged: (v) =>
                          update((p) => p.copyWith(backgroundPatterns: v)),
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
              ],
            ),
          ),
        ],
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
        border: Border.all(color: Soft.hairline(p.border)),
        boxShadow: Soft.shadows(context),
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

/// Links to the pages that used to be groups here.
class _Pages extends StatelessWidget {
  const _Pages();

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    Widget link(IconData icon, String title, String subtitle, String path) =>
        ListTile(
          leading: Icon(icon, color: p.ink),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.go(path),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            link(
              Icons.manage_accounts_outlined,
              'Account',
              'Profile and sync',
              AccountScreen.path,
            ),
            const Divider(height: 1),
            link(
              Icons.tune,
              'Preferences',
              'Study plan and reminders',
              PreferencesScreen.path,
            ),
            const Divider(height: 1),
            link(
              Icons.workspace_premium_outlined,
              'Subscription',
              'Your plan and usage',
              SubscriptionsScreen.path,
            ),
          ],
        ),
      ),
    );
  }
}
