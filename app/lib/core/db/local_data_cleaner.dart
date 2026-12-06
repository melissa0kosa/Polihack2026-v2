import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../storage/lecture_file_uploader.dart';
import '../moodle/moodle_account.dart';
import '../moodle/moodle_sync.dart';
import '../sync/sync_providers.dart';
import 'database.dart';

/// Removes the signed-in user's data from this device on sign-out (issue #63), so it cannot
/// sync into the next account.
///
/// Call it **after** signing out of Supabase:
/// ```dart
/// final cleaner = ref.read(localDataCleanerProvider);
/// final unsynced = await cleaner.unsyncedChanges(); // warn if > 0
/// await Supabase.instance.client.auth.signOut();
/// await cleaner.clear();
/// ```
class LocalDataCleaner {
  LocalDataCleaner(
    this._db, {
    this.moodle,
    this.moodleDownloads,
    this.lectureFileDownloads,
    this.waitForSync,
  });

  final AppDatabase _db;

  /// Signed out on [clear], so the next user does not get this user's Moodle courses.
  final MoodleAccountService? moodle;

  /// Folder of downloaded Moodle files, deleted on [clear].
  final Future<Directory> Function()? moodleDownloads;

  /// Folder of lecture files downloaded from the cloud (#188), deleted on [clear], so the next
  /// person signing in on this PC doesn't find them.
  final Future<Directory> Function()? lectureFileDownloads;

  /// Waits for a running sync round to finish.
  final Future<void> Function()? waitForSync;

  /// Local rows not uploaded yet. They are lost by [clear]: offer to sync first when > 0.
  Future<int> unsyncedChanges() async {
    var total = 0;
    for (final table in _db.allTables) {
      final row = await _db
          .customSelect(
            'SELECT COUNT(*) AS n FROM ${table.actualTableName} WHERE dirty = 1',
            readsFrom: {table},
          )
          .getSingle();
      total += row.read<int>('n');
    }
    return total;
  }

  /// Deletes every row of the local database, signs out of Moodle and deletes the downloaded
  /// Moodle files. The rows are removed only on this device (not soft-deleted, not synced).
  /// Settings of the device itself (theme, reminder time) stay.
  Future<void> clear() async {
    // A sync round in progress could otherwise write the previous user's rows back.
    await waitForSync?.call();
    await _db.transaction(() async {
      for (final table in _db.allTables) {
        await _db.delete(table).go();
      }
    });
    try {
      // Signing out of Sparq keeps the Moodle account linked to it (contracts §2.18).
      await moodle?.signOut(unlink: false);
    } catch (e) {
      debugPrint('Sign-out cleanup: Moodle sign-out failed: $e');
    }
    for (final (name, folder) in [
      ('Moodle files', moodleDownloads),
      ('downloaded lecture files', lectureFileDownloads),
    ]) {
      if (folder == null) continue;
      try {
        final dir = await folder();
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (e) {
        // A file still open (e.g. being uploaded) is removed with the next clear.
        debugPrint('Sign-out cleanup: could not delete $name: $e');
      }
    }
  }
}

final localDataCleanerProvider = Provider<LocalDataCleaner>(
  (ref) => LocalDataCleaner(
    ref.watch(appDatabaseProvider),
    moodle: ref.watch(moodleAccountServiceProvider),
    moodleDownloads: MoodleSyncService.defaultDirectory,
    lectureFileDownloads: LectureFileUploader.defaultDownloads,
    waitForSync: () =>
        ref.read(syncControllerProvider)?.idle() ?? Future.value(),
  ),
);
