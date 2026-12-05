import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../app/theme_mode.dart';
import '../../core/config.dart';
import '../account/widgets/account_section.dart';
import '../courses/widgets/state_views.dart';
import 'widgets/reminder_section.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    final prefs = ref.watch(userPrefsProvider);
    final notifier = ref.read(userPrefsProvider.notifier);
    final config = AppConfig.fromEnvironment();
    void update(UserPrefs Function(UserPrefs) change) =>
        notifier.update(change);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: MaxWidth(
        width: 760,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _Group(
              title: 'Appearance',
              children: [
                _Row(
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
                const SizedBox(height: 8),
                Text('Colour', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final c in ColorPalette.values)
                      _PaletteSwatch(
                        choice: c,
                        selected: prefs.palette == c,
                        onTap: () => update((p) => p.copyWith(palette: c)),
                      ),
                  ],
                ),
              ],
            ),
            _Group(
              title: 'Reading',
              subtitle:
                  'Spacing helps most readers more than a special font. '
                  'Try a setting and check the preview.',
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
                            'Recommended. Letters that are easy to tell '
                            'apart (I l 1, O 0, b d).',
                      ),
                      _FontOption(
                        font: ReadingFont.openDyslexic,
                        description:
                            'Weighted letter bottoms. Some readers with '
                            'dyslexia find it more comfortable.',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                _Row(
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
                _Row(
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
                  onChanged: (v) => update((p) => p.copyWith(reduceMotion: v)),
                ),
              ],
            ),
            _Group(
              title: 'Study',
              children: [
                _Row(
                  label: 'Default session length',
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
            _Group(title: 'Reminders', children: const [ReminderSection()]),
            _Group(title: 'Account', children: const [AccountSection()]),
            _Group(
              title: 'Sync',
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    config.hasSupabase ? Icons.cloud_done : Icons.cloud_off,
                  ),
                  title: Text(
                    config.hasSupabase
                        ? 'Supabase configured'
                        : 'Supabase not configured (see app/README.md)',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A titled card of settings.
class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children, this.subtitle});

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: theme.textTheme.titleLarge),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(subtitle!, style: theme.textTheme.bodySmall),
              ],
              const SizedBox(height: 16),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

/// A label with its control; the control wraps below on narrow windows.
class _Row extends StatelessWidget {
  const _Row({required this.label, required this.control});

  final String label;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 8,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          control,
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
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('PREVIEW', style: theme.textTheme.labelSmall),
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

/// One colour choice, drawn as its light half and its dark half.
class _PaletteSwatch extends StatelessWidget {
  const _PaletteSwatch({
    required this.choice,
    required this.selected,
    required this.onTap,
  });

  final ColorPalette choice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final current = AppPalette.of(context);
    final light = AppPalette.forChoice(choice, Brightness.light);
    final dark = AppPalette.forChoice(choice, Brightness.dark);

    Widget half(AppPalette p) => Expanded(
      child: Container(
        color: p.background,
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 8,
              width: 44,
              decoration: BoxDecoration(
                color: p.ink,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              height: 6,
              width: 60,
              decoration: BoxDecoration(
                color: p.border,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const Spacer(),
            Row(
              children: [
                Container(
                  height: 14,
                  width: 30,
                  decoration: BoxDecoration(
                    color: p.accent,
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                const SizedBox(width: 4),
                Container(
                  height: 14,
                  width: 14,
                  decoration: BoxDecoration(
                    color: p.accentSoft,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    return Semantics(
      selected: selected,
      button: true,
      label: '${choice.label} colours',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 180,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? current.accent : current.border,
              width: selected ? 2.5 : 1,
            ),
          ),
          child: Column(
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(12),
                ),
                child: SizedBox(
                  height: 72,
                  child: Row(children: [half(light), half(dark)]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        choice.label,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    if (selected)
                      Icon(Icons.check_circle, size: 18, color: current.accent),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
