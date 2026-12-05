import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data/sources_providers.dart';
import 'widgets/moodle_section.dart';
import 'widgets/watched_folders_section.dart';

/// Where lectures come from: watched folders and Moodle.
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
                            'Preview: folder watching and Moodle sync are not '
                            'connected yet. Changes here last until you close '
                            'the app.',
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
