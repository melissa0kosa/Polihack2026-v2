import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../sources/data/sources_providers.dart';

/// Top of Courses: where the lectures come from, with a way to manage it.
/// Opens the Sources page, which lives under Courses.
class SyncSourcesBar extends ConsumerWidget {
  const SyncSourcesBar({super.key});

  static const path = '/courses/sources';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final folders = ref.watch(watchedFoldersProvider).value ?? const [];
    final moodle = ref.watch(moodleConnectionProvider).value;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Material(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => context.go(path),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: LayoutBuilder(
              builder: (context, c) {
                final pills = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'LECTURES COME FROM',
                      style: theme.textTheme.labelSmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _SourcePill(
                          icon: Icons.cloud_sync_outlined,
                          label: 'Teams / OneDrive',
                          status: switch (folders.length) {
                            0 => 'no folders',
                            1 => '1 folder',
                            final n => '$n folders',
                          },
                          connected: folders.isNotEmpty,
                        ),
                        _SourcePill(
                          icon: Icons.school_outlined,
                          label: 'Moodle',
                          status: moodle == null
                              ? 'not connected'
                              : 'connected',
                          connected: moodle != null,
                        ),
                        const _SourcePill(
                          icon: Icons.language,
                          label: 'Canvas',
                          status: 'coming soon',
                          connected: false,
                        ),
                      ],
                    ),
                  ],
                );
                final manage = TextButton.icon(
                  onPressed: () => context.go(path),
                  icon: const Icon(Icons.tune, size: 18),
                  label: const Text('Manage'),
                );
                // Narrow windows: the button goes under the sources.
                if (c.maxWidth < 520) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      pills,
                      Align(alignment: Alignment.centerRight, child: manage),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: pills),
                    const SizedBox(width: 8),
                    manage,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SourcePill extends StatelessWidget {
  const _SourcePill({
    required this.icon,
    required this.label,
    required this.status,
    required this.connected,
  });

  final IconData icon;
  final String label;
  final String status;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: connected ? p.raised : Colors.transparent,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: connected ? p.accent : p.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: connected ? p.accent : p.muted),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: connected ? p.ink : p.muted,
                    ),
                  ),
                  TextSpan(
                    text: ' · $status',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: p.muted,
                    ),
                  ),
                ],
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
