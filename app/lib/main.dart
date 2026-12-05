import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/config.dart';
import 'core/db/database.dart';
import 'core/db/plan_refresher.dart';
import 'core/moodle/moodle_sync.dart';
import 'core/notifications/reminders.dart';
import 'core/storage/legacy_data_folder.dart';
import 'core/storage/lecture_file_uploader.dart';
import 'core/sync/sync_providers.dart';
import 'core/watcher/folder_watcher.dart';
import 'core/watcher/upload_queue.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before anything opens the database, preferences or the saved session:
  // bring the data of versions before the rename to Sparq along (#219).
  await moveLegacyDataFolder();

  // Supabase is optional: without SUPABASE_URL / SUPABASE_ANON_KEY the app runs local only.
  final config = AppConfig.fromEnvironment();
  if (config.hasSupabase) {
    try {
      await Supabase.initialize(
        url: config.supabaseUrl,
        publishableKey: config.supabaseAnonKey,
      );
    } on Object catch (e) {
      debugPrint('Supabase not available, running local only: $e');
    }
  }

  final container = ProviderContainer(
    overrides: [
      // Demo mode (#121) starts from a fresh database each run, filled from
      // the demo pack, and never touches the real one.
      if (config.demoData)
        appDatabaseProvider.overrideWith((ref) {
          final db = AppDatabase(DatabaseConnection(NativeDatabase.memory()));
          ref.onDispose(db.close);
          return db;
        }),
    ],
  );
  if (!config.demoData) {
    // Starts background sync (no-op without Supabase or while signed out).
    container.read(syncControllerProvider);
    // Watches the folders added on the Sources screen and uploads new lectures.
    container.read(folderWatcherProvider);
    container.read(lectureUploadQueueProvider);
    // Brings in new Moodle files after sign-in and every 30 minutes.
    container.read(moodleSyncControllerProvider);
    // Schedules the daily study reminders (shown even when the app is closed).
    container.read(reminderSchedulerProvider);
    // Regenerates study plans when lectures change and every new day (#119).
    container.read(planRefresherProvider);
    // Uploads lecture files to the cloud, so they open on every device (#188).
    container.read(lectureFileUploaderProvider);
  }
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const StudyApp(showStartScreen: true),
    ),
  );
}
