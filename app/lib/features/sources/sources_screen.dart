import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data/sources_providers.dart';
import 'widgets/moodle_section.dart';
import 'widgets/watched_folders_section.dart';

/// Where the courses' lectures come from: watched folders and Moodle. Opened
/// from the Courses screen ("Lectures come from … Manage").
class SourcesScreen extends ConsumerWidget {
  const SourcesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDemo =
        ref.watch(watchedFoldersServiceProvider).isDemo ||
        ref.watch(moodleAuthServiceProvider).isDemo;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Sources')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                'Connect these once. New lecture files are picked up by '
                'themselves and show up in Courses. To add a single subject, '
                'use “Start learning a subject” on Courses.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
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
                            'Preview (demo mode): nothing here reaches a real '
                            'Moodle or watches real folders, and changes last '
                            'until you close the app. Sign in to Moodle with '
                            'username “demo” and password “demo”.',
                            style: TextStyle(
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const WatchedFoldersSection(),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Divider(),
              ),
              const MoodleSection(),
            ],
          ),
        ),
      ),
    );
  }
}
