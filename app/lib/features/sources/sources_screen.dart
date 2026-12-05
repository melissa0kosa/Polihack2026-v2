import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data/sources_providers.dart';
import 'widgets/moodle_section.dart';
import 'widgets/watched_folders_section.dart';

/// One place lectures come from, opened from its tile on Courses.
enum SourceKind {
  folders('folders', 'Teams / OneDrive folders'),
  moodle('moodle', 'Moodle');

  const SourceKind(this.id, this.title);
  final String id;
  final String title;

  static SourceKind? parse(String? id) =>
      values.where((k) => k.id == id).firstOrNull;
}

/// Where the courses' lectures come from. With [only], just that source
/// (each tile on Courses opens its own page); without it, all of them.
class SourcesScreen extends ConsumerWidget {
  const SourcesScreen({super.key, this.only});

  final SourceKind? only;

  /// The address of one source's page.
  static String pathFor(SourceKind kind) => '/courses/sources?show=${kind.id}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDemo =
        ref.watch(watchedFoldersServiceProvider).isDemo ||
        ref.watch(moodleAuthServiceProvider).isDemo;
    final theme = Theme.of(context);
    final showFolders = only == null || only == SourceKind.folders;
    final showMoodle = only == null || only == SourceKind.moodle;
    final demoText = switch (only) {
      SourceKind.folders =>
        'Demo mode: folders are not watched for real. Changes last until you '
            'close the app.',
      SourceKind.moodle =>
        'Demo mode: no real Moodle. Sign in with username “demo” and '
            'password “demo”.',
      null =>
        'Demo mode: nothing here connects for real. To try Moodle, sign in '
            'with username “demo” and password “demo”.',
    };

    return Scaffold(
      appBar: AppBar(title: Text(only?.title ?? 'Sources')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (only == null) ...[
                Text(
                  'Connect once. New lecture files then show up in Courses by '
                  'themselves.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
              ],
              if (isDemo)
                Card(
                  color: theme.colorScheme.secondaryContainer,
                  margin: const EdgeInsets.only(bottom: 24),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Icon(
                          Icons.science_outlined,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            demoText,
                            style: TextStyle(
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (showFolders) const WatchedFoldersSection(),
              if (showFolders && showMoodle)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Divider(),
                ),
              if (showMoodle) MoodleSection(showTitle: only == null),
            ],
          ),
        ),
      ),
    );
  }
}
