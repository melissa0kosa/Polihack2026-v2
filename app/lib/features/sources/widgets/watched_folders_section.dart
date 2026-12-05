import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/folder_survey.dart';
import '../data/sources_providers.dart';
import '../data/watched_folders.dart';

/// List of watched folders with add and remove.
class WatchedFoldersSection extends ConsumerStatefulWidget {
  const WatchedFoldersSection({super.key});

  @override
  ConsumerState<WatchedFoldersSection> createState() =>
      _WatchedFoldersSectionState();
}

class _WatchedFoldersSectionState extends ConsumerState<WatchedFoldersSection> {
  bool _busy = false;

  void _snack(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _add() async {
    setState(() => _busy = true);
    try {
      final path = await ref.read(folderPickerProvider).pickFolder();
      if (path == null || !mounted) return;
      await ref.read(watchedFoldersServiceProvider).addFolder(path);
      final name = WatchedFolder(id: '', path: path).name;
      // The folder dialog shows no files, so say what was found (#178).
      FolderSurvey? survey;
      try {
        survey = await ref.read(folderSurveyorProvider)(path);
      } catch (_) {}
      if (!mounted) return;
      _snack(switch (survey) {
        null => 'Watching $name',
        FolderSurvey(lectures: 0) =>
          'Watching $name. No lectures found yet. '
              '${survey.nothingFoundReason}',
        FolderSurvey(lectures: 1) => 'Found 1 lecture in $name',
        FolderSurvey(:final lectures) => 'Found $lectures lectures in $name',
      });
    } on FolderException catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack(const FolderException(FolderErrorCode.unknown).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(WatchedFolder folder) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Stop watching “${folder.name}”?'),
        content: const Text(
          'New files in this folder will no longer be picked up. Lectures '
          'already found stay in the app.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Stop watching'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(watchedFoldersServiceProvider).removeFolder(folder.id);
      _snack('Stopped watching ${folder.name}');
    } catch (_) {
      _snack('Could not remove the folder. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final folders = ref.watch(watchedFoldersProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Watched folders', style: theme.textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          'Pick the folders where your course files arrive, for example your '
          'OneDrive or Teams sync folder. New PDF, PowerPoint and recording '
          'files are picked up automatically.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        switch (folders) {
          AsyncData(value: final list) when list.isEmpty => Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'No folders yet.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ),
          AsyncData(value: final list) => Column(
            children: [
              for (final folder in list)
                _FolderTile(folder: folder, onRemove: () => _remove(folder)),
            ],
          ),
          AsyncError() => Row(
            children: [
              Icon(Icons.error_outline, color: theme.colorScheme.error),
              const SizedBox(width: 8),
              const Expanded(child: Text('Could not load watched folders.')),
              TextButton(
                onPressed: () => ref.invalidate(watchedFoldersProvider),
                child: const Text('Retry'),
              ),
            ],
          ),
          _ => const LinearProgressIndicator(),
        },
        const SizedBox(height: 12),
        FilledButton.tonalIcon(
          onPressed: _busy ? null : _add,
          icon: const Icon(Icons.create_new_folder_outlined),
          label: const Text('Add folder'),
        ),
      ],
    );
  }
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({required this.folder, required this.onRemove});

  final WatchedFolder folder;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (
      IconData icon,
      String status,
      Color? color,
    ) = switch (folder.status) {
      FolderStatus.watching => (
        Icons.folder,
        folder.lectureCount == 1
            ? 'Watching · 1 lecture found'
            : 'Watching · ${folder.lectureCount} lectures found',
        null,
      ),
      FolderStatus.missing => (
        Icons.folder_off,
        'Folder not found. It may have been moved or deleted.',
        scheme.error,
      ),
      FolderStatus.error => (
        Icons.folder_off,
        'This folder cannot be read.',
        scheme.error,
      ),
    };
    return Card(
      key: ValueKey(folder.id),
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(icon, color: color ?? scheme.primary),
        title: Text(folder.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(folder.path, overflow: TextOverflow.ellipsis),
            Text(status, style: TextStyle(color: color)),
          ],
        ),
        isThreeLine: true,
        trailing: IconButton(
          tooltip: 'Stop watching',
          icon: const Icon(Icons.delete_outline),
          onPressed: onRemove,
        ),
      ),
    );
  }
}
