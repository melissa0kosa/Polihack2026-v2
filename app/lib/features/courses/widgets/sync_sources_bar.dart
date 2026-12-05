import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../sources/data/sources_providers.dart';

/// "Synced from": where the courses' lectures come from. A pill lights up
/// once that source is connected on the Sources screen.
class SyncSourcesBar extends ConsumerWidget {
  const SyncSourcesBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final teams = ref.watch(watchedFoldersProvider).value?.isNotEmpty ?? false;
    final moodle = ref.watch(moodleConnectionProvider).value != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Synced from', style: Theme.of(context).textTheme.labelMedium),
          _SyncPill(label: 'MS Teams', connected: teams),
          _SyncPill(label: 'Moodle', connected: moodle),
          const _SyncPill(label: 'Canvas', connected: false, soon: true),
        ],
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
        : 'not connected: tap to set up';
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
                    color: connected ? p.accent : Colors.transparent,
                    border: Border.all(color: connected ? p.accent : p.muted),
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
