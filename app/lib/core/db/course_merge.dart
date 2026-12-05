import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../sync/sync_providers.dart';
import 'database.dart';

/// What merging course B into course A does (contracts §2.14), for the confirmation dialog:
/// "12 lectures move, 3 duplicates removed, your review history is kept".
class MergeCounts {
  const MergeCounts({
    required this.movedLectures,
    required this.removedDuplicates,
    required this.keptReviews,
  });

  factory MergeCounts.fromJson(Map<String, Object?> json) => MergeCounts(
    movedLectures: (json['moved_lectures']! as num).toInt(),
    removedDuplicates: (json['removed_duplicates']! as num).toInt(),
    keptReviews: (json['kept_reviews']! as num).toInt(),
  );

  final int movedLectures;
  final int removedDuplicates;
  final int keptReviews;
}

/// Why a merge could not run.
enum MergeErrorCode {
  /// Either course is missing, deleted or another user's (`course_not_found`).
  courseNotFound,

  /// A and B are the same course (`same_course`).
  sameCourse,

  /// No network or not signed in: merging needs the server (§2.14).
  offline,

  /// Anything else the server returned.
  unknown,
}

class MergeException implements Exception {
  const MergeException(this.code, [this.detail]);

  final MergeErrorCode code;
  final Object? detail;

  @override
  String toString() => 'MergeException($code, $detail)';
}

/// Calls `merge_courses(target, source, dry_run)` on the server and returns its JSON result.
typedef MergeCall = Future<Object?> Function(
  String targetId,
  String sourceId,
  bool dryRun,
);

/// Merges course B ("source") into course A ("target") with the Supabase function
/// `merge_courses` (contracts §2.14, #140). Screens call [preview] for the dialog, then
/// [merge].
class CourseMerger {
  CourseMerger(this._db, {required MergeCall call, required this.sync})
    : _call = call; // ignore: prefer_initializing_formals

  final AppDatabase _db;
  final MergeCall _call;

  /// Runs one sync round; null when it could not (offline, signed out).
  final Future<Object?> Function() sync;

  /// The counts for the dialog; changes nothing.
  Future<MergeCounts> preview(String targetId, String sourceId) =>
      _run(targetId, sourceId, dryRun: true);

  /// Merges [sourceId] into [targetId]. Local edits are pushed first, so the server merges the
  /// newest data; afterwards the moved rows are pulled. This device's watched folder of the
  /// merged course moves to the target when the target has none, so it stays watched.
  Future<MergeCounts> merge(String targetId, String sourceId) async {
    if (targetId == sourceId) {
      throw const MergeException(MergeErrorCode.sameCourse);
    }
    if (await sync() == null) {
      throw const MergeException(MergeErrorCode.offline);
    }
    final counts = await _run(targetId, sourceId, dryRun: false);
    await _keepFolder(targetId, sourceId);
    // The server already changed: a failed pull only delays the local copy until the next
    // round, so it is not an error here.
    await sync();
    return counts;
  }

  Future<MergeCounts> _run(
    String targetId,
    String sourceId, {
    required bool dryRun,
  }) async {
    if (targetId == sourceId) {
      throw const MergeException(MergeErrorCode.sameCourse);
    }
    final Object? result;
    try {
      result = await _call(targetId, sourceId, dryRun);
    } on MergeException {
      rethrow;
    } on SocketException catch (e) {
      throw MergeException(MergeErrorCode.offline, e);
    } on TimeoutException catch (e) {
      throw MergeException(MergeErrorCode.offline, e);
    } catch (e) {
      final text = e.toString();
      if (text.contains('course_not_found')) {
        throw MergeException(MergeErrorCode.courseNotFound, e);
      }
      if (text.contains('same_course')) {
        throw MergeException(MergeErrorCode.sameCourse, e);
      }
      if (e is AuthException || text.contains('SocketException')) {
        throw MergeException(MergeErrorCode.offline, e);
      }
      throw MergeException(MergeErrorCode.unknown, e);
    }
    if (result is! Map) throw MergeException(MergeErrorCode.unknown, result);
    try {
      return MergeCounts.fromJson(Map<String, Object?>.from(result));
    } on Object catch (e) {
      throw MergeException(MergeErrorCode.unknown, e);
    }
  }

  /// `folder_path` is local only (§2.1), so the server cannot move it.
  Future<void> _keepFolder(String targetId, String sourceId) =>
      _db.transaction(() async {
        Future<CourseRow?> course(String id) => (_db.select(
          _db.courses,
        )..where((c) => c.id.equals(id))).getSingleOrNull();
        final target = await course(targetId);
        final source = await course(sourceId);
        final folder = source?.folderPath;
        if (target == null || folder == null) return;
        await (_db.update(_db.courses)..where((c) => c.id.equals(sourceId)))
            .write(const CoursesCompanion(folderPath: Value(null)));
        // One watched folder per course for now.
        if (target.folderPath != null) return;
        await (_db.update(_db.courses)..where((c) => c.id.equals(targetId)))
            .write(CoursesCompanion(folderPath: Value(folder)));
        await (_db.update(_db.courseSources)..where(
              (s) =>
                  s.courseId.isIn([targetId, sourceId]) &
                  s.kind.equals('folder') &
                  s.deletedAt.isNull() &
                  s.folderPath.isNull(),
            ))
            .write(CourseSourcesCompanion(folderPath: Value(folder)));
      });
}

/// The merger, or null when Supabase is not configured (local-only build: no merging).
final courseMergerProvider = Provider<CourseMerger?>((ref) {
  final client = ref.watch(supabaseClientProvider);
  final controller = ref.watch(syncControllerProvider);
  if (client == null || controller == null) return null;
  return CourseMerger(
    ref.watch(appDatabaseProvider),
    call: (target, source, dryRun) => client
        .rpc<Object?>(
          'merge_courses',
          params: {
            'target_course_id': target,
            'source_course_id': source,
            'dry_run': dryRun,
          },
        )
        .timeout(const Duration(seconds: 30)),
    sync: controller.syncNow,
  );
});
