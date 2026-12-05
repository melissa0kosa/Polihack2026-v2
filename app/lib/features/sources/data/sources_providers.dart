import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/watcher/folder_watcher.dart';

import 'folder_picker.dart';
import 'moodle_auth.dart';
import 'watched_folders.dart';

/// The folder watcher (#14), or an in-memory stand-in with `--dart-define=DEMO_DATA=true`.
final watchedFoldersServiceProvider = Provider<WatchedFoldersService>((ref) {
  if (!AppConfig.fromEnvironment().demoData) {
    return ref.watch(folderWatcherProvider);
  }
  final service = InMemoryWatchedFoldersService();
  ref.onDispose(service.dispose);
  return service;
});

/// Stand-in until the Moodle client (#16) replaces this provider's body.
final moodleAuthServiceProvider = Provider<MoodleAuthService>((ref) {
  final service = FakeMoodleAuthService();
  ref.onDispose(service.dispose);
  return service;
});

final folderPickerProvider = Provider<FolderPicker>(
  (ref) => const SystemFolderPicker(),
);

final watchedFoldersProvider = StreamProvider<List<WatchedFolder>>(
  (ref) => ref.watch(watchedFoldersServiceProvider).watchFolders(),
);

final moodleConnectionProvider = StreamProvider<MoodleConnection?>(
  (ref) => ref.watch(moodleAuthServiceProvider).watchConnection(),
);
