import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../app/theme_mode.dart';
import '../sources/data/sources_providers.dart';

/// Toolbar above every section: where lectures sync from, light/dark, and
/// the dyslexia-friendly font.
class StudyTopBar extends ConsumerWidget {
  const StudyTopBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = AppPalette.of(context);
    final teams = ref.watch(watchedFoldersProvider).value?.isNotEmpty ?? false;
    final moodle = ref.watch(moodleConnectionProvider).value != null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final dyslexic = ref.watch(dyslexiaFontProvider);

    final sync = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('Synced from', style: Theme.of(context).textTheme.labelMedium),
        _SyncPill(label: 'MS Teams', connected: teams),
        _SyncPill(label: 'Moodle', connected: moodle),
        const _SyncPill(label: 'Canvas', connected: false, soon: true),
      ],
    );

    final toggles = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SegmentedButton<Brightness>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(
              value: Brightness.light,
              label: Text('Light'),
              icon: Icon(Icons.light_mode_outlined, size: 18),
            ),
            ButtonSegment(
              value: Brightness.dark,
              label: Text('Dark'),
              icon: Icon(Icons.dark_mode_outlined, size: 18),
            ),
          ],
          selected: {dark ? Brightness.dark : Brightness.light},
          onSelectionChanged: (s) => ref
              .read(themeModeProvider.notifier)
              .set(
                s.single == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
              ),
        ),
        _DyslexiaToggle(
          on: dyslexic,
          onChanged: ref.read(dyslexiaFontProvider.notifier).set,
        ),
      ],
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.background,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 8,
            children: [sync, toggles],
          ),
        ),
      ),
    );
  }
}

class _SyncPill extends StatelessWidget {
  const _SyncPill({
    required this.label,
    required this.connected,
    this.soon = false,
  });

  final String label;
  final bool connected;
  final bool soon;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final status = soon
        ? 'coming soon'
        : connected
        ? 'synced'
        : 'not connected';
    return Tooltip(
      message: '$label: $status',
      child: Material(
        color: connected ? p.raised : p.surface,
        shape: StadiumBorder(side: BorderSide(color: p.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: soon ? null : () => context.go('/sources'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: connected ? p.ink : Colors.transparent,
                    border: Border.all(color: connected ? p.ink : p.muted),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: connected ? p.ink : p.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DyslexiaToggle extends StatelessWidget {
  const _DyslexiaToggle({required this.on, required this.onChanged});

  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Semantics(
      toggled: on,
      label: 'Dyslexia font',
      child: Material(
        color: on ? p.ink : p.raised,
        shape: StadiumBorder(side: BorderSide(color: on ? p.ink : p.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => onChanged(!on),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.text_fields,
                  size: 18,
                  color: on ? p.background : p.subtle,
                ),
                const SizedBox(width: 8),
                Text(
                  'Dyslexia Font: ${on ? 'On' : 'Off'}',
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: on ? p.background : p.subtle),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
