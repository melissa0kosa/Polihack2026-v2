import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/course_sources.dart';
import '../db/database.dart';
import 'folder_watcher.dart';

/// Removing a course's sources (contracts §2.13, #140), for the course's sources list.
///
/// * [unlinkOnThisDevice]: the default when a folder is removed. Only this device stops
///   watching it; nothing is deleted or synced.
/// * [preview] + [remove]: **Remove from course**, after a confirmation with the counts.
class SourceRemover {
  SourceRemover(
    this._db, {
    required Future<void> Function(String courseId) stopWatching,
  }) : _stopWatching = stopWatching; // ignore: prefer_initializing_formals

  final AppDatabase _db;
  final Future<void> Function(String courseId) _stopWatching;

  /// Clears the course's folder on this device (§2.13 "Unlink on this device").
  Future<void> unlinkOnThisDevice(String courseId) => _stopWatching(courseId);

  /// How many lectures and cards [remove] would take away.
  Future<SourceRemoval> preview(String sourceId) =>
      CourseSourcesRepository.previewRemove(_db, sourceId);

  /// Removes the source from its course on every device. A folder stops being watched here
  /// first, so the watcher does not add its files back.
  Future<SourceRemoval> remove(String sourceId) async {
    final source = await (_db.select(
      _db.courseSources,
    )..where((s) => s.id.equals(sourceId))).getSingleOrNull();
    if (source == null || source.deletedAt != null) {
      return const SourceRemoval(lectures: 0, cards: 0);
    }
    if (source.kind == 'folder') await _stopWatching(source.courseId);
    return CourseSourcesRepository.removeSource(_db, sourceId);
  }
}

final sourceRemoverProvider = Provider<SourceRemover>((ref) {
  final watcher = ref.watch(folderWatcherProvider);
  return SourceRemover(
    ref.watch(appDatabaseProvider),
    stopWatching: watcher.removeFolder,
  );
});
