import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../sources/data/sources_providers.dart';
import '../../sources/sources_screen.dart';
import '../../../app/theme_soft.dart';

/// Top of Courses: the places lectures come from, each with a clear action
/// (Add folder / Connect / Manage). The actions open Sources, under Courses.
class SyncSourcesBar extends ConsumerWidget {
  const SyncSourcesBar({super.key});

  static const path = '/courses/sources';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final folders = ref.watch(watchedFoldersProvider).value ?? const [];
    final moodle = ref.watch(moodleConnectionProvider).value;
    // Each source opens its own page.
    void open(SourceKind kind) => context.go(SourcesScreen.pathFor(kind));

    final tiles = [
      _SourceTile(
        icon: Icons.folder_outlined,
        name: 'Teams / OneDrive',
        status: switch (folders.length) {
          0 => 'No folder yet',
          1 => '1 folder',
          final n => '$n folders',
        },
        connected: folders.isNotEmpty,
        action: folders.isEmpty ? 'Add folder' : 'Manage',
        onPressed: () => open(SourceKind.folders),
      ),
      _SourceTile(
        icon: Icons.school_outlined,
        name: 'Moodle',
        status: moodle == null ? 'Not connected' : 'Connected',
        connected: moodle != null,
        action: moodle == null ? 'Connect' : 'Manage',
        onPressed: () => open(SourceKind.moodle),
      ),
      const _SourceTile(
        icon: Icons.language,
        name: 'Canvas',
        status: 'Coming soon',
        connected: false,
        action: 'Connect',
        onPressed: null,
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Soft.hairline(p.border)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Lecture sources', style: theme.textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(
              'Connect once. New lectures then show up here by themselves.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, c) => c.maxWidth >= 640
                  ? IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, t) in tiles.indexed) ...[
                            if (i > 0) const SizedBox(width: 8),
                            Expanded(child: t),
                          ],
                        ],
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, t) in tiles.indexed) ...[
                          if (i > 0) const SizedBox(height: 8),
                          t,
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One source: what it is, whether it's connected, and one button.
class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.icon,
    required this.name,
    required this.status,
    required this.connected,
    required this.action,
    required this.onPressed,
  });

  final IconData icon;
  final String name;
  final String status;
  final bool connected;
  final String action;

  /// Null: not available (the button shows disabled).
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final available = onPressed != null;
    // Compact, so it fits the tile; still a real, labelled button.
    final style = ButtonStyle(
      visualDensity: VisualDensity.compact,
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      ),
    );
    final button = connected
        ? OutlinedButton(
            onPressed: onPressed,
            style: style,
            child: Text(action),
          )
        : FilledButton(onPressed: onPressed, style: style, child: Text(action));
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: available ? p.raised : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Soft.hairline(p.border)),
        boxShadow: Soft.shadows(context),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: available ? p.subtle : p.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  name,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: available ? p.ink : p.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              if (connected) ...[
                Icon(Icons.check_circle, size: 14, color: p.accent),
                const SizedBox(width: 4),
              ],
              Flexible(child: Text(status, style: theme.textTheme.bodySmall)),
            ],
          ),
          const SizedBox(height: 10),
          button,
        ],
      ),
    );
  }
}
