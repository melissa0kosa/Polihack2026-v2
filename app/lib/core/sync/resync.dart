import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/sources/data/moodle_auth.dart' show MoodleErrorCode;
import '../db/database.dart';
import '../moodle/moodle_sync.dart';
import '../watcher/folder_watcher.dart';
import '../watcher/lecture_retry.dart';
import '../watcher/upload_queue.dart';
import 'sync_providers.dart';

/// Why a resync could not do everything (#143). The rest still ran: e.g. a Moodle error still
/// syncs with the cloud.
enum ResyncProblem {
  /// The course or lecture does not exist (any more).
  notFound,

  /// The watched folder, or the lecture's file, is not on this device (added on another one).
  notOnThisDevice,

  /// The watched folder, or the lecture's file, was moved or deleted.
  fileMissing,

  /// No Moodle account is connected (or it is another Moodle site).
  moodleNotConnected,

  /// Moodle refused the saved login: sign in again.
  moodleSignIn,

  /// Moodle could not be reached.
  moodleOffline,

  /// Moodle answered with another error.
  moodleFailed,

  /// Syncing with the cloud (Supabase) failed.
  cloudFailed,

  /// Something unexpected; see the log.
  failed,
}

/// What a resync found.
@immutable
class ResyncResult {
  const ResyncResult({
    this.newLectures = 0,
    this.updatedLectures = 0,
    this.retried = false,
    this.problem,
  });

  /// Lectures that did not exist before.
  final int newLectures;

  /// Lectures whose file changed; they are processed again.
  final int updatedLectures;

  /// A failed lecture was sent to be processed again ([ResyncService.resyncLecture]).
  final bool retried;

  final ResyncProblem? problem;

  /// Nothing new, nothing changed, no problem: "Up to date".
  bool get upToDate =>
      newLectures == 0 && updatedLectures == 0 && !retried && problem == null;

  @override
  String toString() =>
      'ResyncResult(new: $newLectures, updated: $updatedLectures, '
      'retried: $retried, problem: $problem)';
}

/// "Resync" buttons for a course and for one lecture (#143). Does on demand what the
/// background services do on their own schedule, then syncs with the cloud.
///
/// - [resyncCourse]: rescans the course's watched folder, or fetches that one Moodle course
///   (downloading files this device has no copy of yet).
/// - [resyncLecture]: re-reads that lecture's file (downloading it from Moodle if this device
///   has no copy yet), retries it if it failed, and moves it to the front of the upload queue
///   if it is waiting.
///
/// New and changed lectures are then processed by the upload queue as usual. Never throws.
class ResyncService {
  ResyncService({
    required AppDatabase db,
    required Future<int> Function(String courseId) scanFolder,
    required Future<void> Function(String courseId, String path) rescanFile,
    required Future<MoodleSyncResult> Function(
      String courseId, {
      String? fileUrl,
      bool fetchMissing,
    })
    syncMoodleCourse,
    required Future<bool> Function() syncCloud,
    required LectureRetry retry,
    required void Function(String lectureId) prioritize,
  }) : _db = db, // ignore: prefer_initializing_formals
       _scanFolder = scanFolder, // ignore: prefer_initializing_formals
       _rescanFile = rescanFile, // ignore: prefer_initializing_formals
       // ignore: prefer_initializing_formals
       _syncMoodleCourse = syncMoodleCourse,
       _syncCloud = syncCloud, // ignore: prefer_initializing_formals
       _retry = retry, // ignore: prefer_initializing_formals
       _prioritize = prioritize; // ignore: prefer_initializing_formals

  final AppDatabase _db;
  final Future<int> Function(String courseId) _scanFolder;
  final Future<void> Function(String courseId, String path) _rescanFile;
  final Future<MoodleSyncResult> Function(
    String courseId, {
    String? fileUrl,
    bool fetchMissing,
  })
  _syncMoodleCourse;

  /// Returns false when the cloud sync failed (true when it worked or is not set up).
  final Future<bool> Function() _syncCloud;
  final LectureRetry _retry;
  final void Function(String lectureId) _prioritize;

  Future<ResyncResult> resyncCourse(String courseId) async {
    try {
      final course =
          await (_db.select(_db.courses)
                ..where((c) => c.id.equals(courseId) & c.deletedAt.isNull()))
              .getSingleOrNull();
      if (course == null) {
        return const ResyncResult(problem: ResyncProblem.notFound);
      }
      final before = await _fileHashes(courseId);
      ResyncProblem? problem;
      // Every source of the course (contracts §2.13): after a merge (#140) a folder course can
      // also have a Moodle source, and the other way round. A course without source rows
      // (local-only build, or not synced since contract v6) uses its own `source`.
      final sources = await (_db.select(
        _db.courseSources,
      )..where((s) => s.courseId.equals(courseId))).get();
      final kinds = sources.isEmpty
          ? {course.source}
          : {
              for (final s in sources)
                if (s.deletedAt == null) s.kind,
            };
      if (kinds.contains('folder')) {
        final folder = course.folderPath;
        if (folder == null) {
          problem = ResyncProblem.notOnThisDevice;
        } else if (!Directory(folder).existsSync()) {
          problem = ResyncProblem.fileMissing;
        } else {
          await _scanFolder(courseId);
        }
      }
      if (kinds.contains('moodle')) {
        // Also downloads files this device has no copy of yet, e.g. lectures
        // that came from another device through sync (#266).
        final moodle = _moodleProblem(
          await _syncMoodleCourse(courseId, fetchMissing: true),
        );
        problem ??= moodle;
      }
      problem = await _cloud(problem);
      final after = await _fileHashes(courseId);
      return ResyncResult(
        newLectures: after.keys.where((id) => !before.containsKey(id)).length,
        updatedLectures: after.entries
            .where((e) => before.containsKey(e.key) && before[e.key] != e.value)
            .length,
        problem: problem,
      );
    } catch (e, s) {
      debugPrint('Resync of course $courseId failed: $e\n$s');
      return const ResyncResult(problem: ResyncProblem.failed);
    }
  }

  Future<ResyncResult> resyncLecture(String lectureId) async {
    try {
      final lecture = await _lecture(lectureId);
      if (lecture == null) {
        return const ResyncResult(problem: ResyncProblem.notFound);
      }
      final file = await (_db.select(
        _db.sourceFiles,
      )..where((f) => f.id.equals(lecture.sourceFileId))).getSingleOrNull();
      final hashBefore = file?.sha256;
      ResyncProblem? problem;
      if (file != null && file.deletedAt == null) {
        switch (file.origin) {
          case 'folder':
            final path = file.localPath;
            if (path == null) {
              problem = ResyncProblem.notOnThisDevice;
            } else if (!File(path).existsSync()) {
              problem = ResyncProblem.fileMissing;
            } else {
              await _rescanFile(lecture.courseId, path);
            }
          case 'moodle':
            final url = file.moodleFileUrl;
            if (url != null) {
              problem = _moodleProblem(
                await _syncMoodleCourse(
                  lecture.courseId,
                  fileUrl: url,
                  fetchMissing: true,
                ),
              );
            }
        }
      }

      final now = await _lecture(lectureId);
      final retried =
          now?.status == 'failed' && await _retry.retryLecture(lectureId);
      if (retried || (await _lecture(lectureId))?.status == 'pending') {
        _prioritize(lectureId);
      }
      problem = await _cloud(problem);

      final hashAfter =
          (await (_db.select(_db.sourceFiles)
                    ..where((f) => f.id.equals(lecture.sourceFileId)))
                  .getSingleOrNull())
              ?.sha256;
      return ResyncResult(
        updatedLectures: hashBefore != null && hashAfter != hashBefore ? 1 : 0,
        retried: retried,
        problem: problem,
      );
    } catch (e, s) {
      debugPrint('Resync of lecture $lectureId failed: $e\n$s');
      return const ResyncResult(problem: ResyncProblem.failed);
    }
  }

  Future<LectureRow?> _lecture(String id) => (_db.select(
    _db.lectures,
  )..where((l) => l.id.equals(id) & l.deletedAt.isNull())).getSingleOrNull();

  /// Live lecture id -> SHA-256 of its source file, to count new and changed lectures.
  Future<Map<String, String?>> _fileHashes(String courseId) async {
    final lectures = await (_db.select(
      _db.lectures,
    )..where((l) => l.courseId.equals(courseId) & l.deletedAt.isNull())).get();
    final files = await (_db.select(
      _db.sourceFiles,
    )..where((f) => f.courseId.equals(courseId))).get();
    final hashOf = {for (final f in files) f.id: f.sha256};
    return {for (final l in lectures) l.id: hashOf[l.sourceFileId]};
  }

  static ResyncProblem? _moodleProblem(MoodleSyncResult result) {
    if (result.error == null) {
      return result.courses == 0 ? ResyncProblem.moodleNotConnected : null;
    }
    return switch (result.error!) {
      MoodleErrorCode.invalidLogin => ResyncProblem.moodleSignIn,
      MoodleErrorCode.network => ResyncProblem.moodleOffline,
      _ => ResyncProblem.moodleFailed,
    };
  }

  /// Syncs with the cloud; keeps an earlier problem, else reports a cloud failure.
  Future<ResyncProblem?> _cloud(ResyncProblem? earlier) async {
    var ok = false;
    try {
      ok = await _syncCloud();
    } catch (e) {
      debugPrint('Resync: cloud sync failed: $e');
    }
    return ok ? earlier : earlier ?? ResyncProblem.cloudFailed;
  }
}

/// For "Resync" buttons:
/// `await ref.read(resyncServiceProvider).resyncCourse(courseId)` or `.resyncLecture(id)`.
final resyncServiceProvider = Provider<ResyncService>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return ResyncService(
    db: db,
    scanFolder: (id) => ref.read(folderWatcherProvider).scanFolder(id),
    rescanFile: (id, path) =>
        ref.read(folderWatcherProvider).rescanFile(id, path),
    syncMoodleCourse: (id, {fileUrl, fetchMissing = false}) => ref
        .read(moodleSyncControllerProvider)
        .syncCourse(id, fileUrl: fileUrl, fetchMissing: fetchMissing),
    syncCloud: () async {
      // No cloud (local only, or signed out): nothing to sync, not a failure.
      final sync = ref.read(syncControllerProvider);
      if (sync == null) return true;
      final result = await sync.syncNow();
      return result != null || sync.failures == 0;
    },
    retry: ref.watch(lectureRetryProvider),
    prioritize: (id) => ref.read(lectureUploadQueueProvider).prioritize(id),
  );
});
