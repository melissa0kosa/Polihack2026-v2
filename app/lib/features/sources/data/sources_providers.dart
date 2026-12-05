import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/moodle/moodle_account.dart';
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

/// The Moodle connector (#16), or a stand-in with `--dart-define=DEMO_DATA=true`.
final moodleAuthServiceProvider = Provider<MoodleAuthService>((ref) {
  if (!AppConfig.fromEnvironment().demoData) {
    return ref.watch(moodleAccountServiceProvider);
  }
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
