import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/database.dart';

/// Sends failed lectures to the worker again (issue #100).
///
/// A retried lecture goes back to `pending` and is marked for sync. The upload queue picks it
/// up at once, and sync pushes `pending` to the server, where it beats the stored `failed`
/// (see `SyncTable.localRequestValues`).
class LectureRetry {
  LectureRetry(this._db, {DateTime Function()? clock})
    : _clock = clock ?? (() => DateTime.now().toUtc());

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// Retries one lecture. Returns false when it is not a failed lecture (nothing changes).
  Future<bool> retryLecture(String lectureId) async =>
      await _retry((l) => l.id.equals(lectureId)) == 1;

  /// Retries every failed lecture of a course. Returns how many.
  Future<int> retryFailed(String courseId) =>
      _retry((l) => l.courseId.equals(courseId));

  Future<int> _retry(Expression<bool> Function($LecturesTable l) which) =>
      (_db.update(_db.lectures)..where(
            (l) => which(l) & l.status.equals('failed') & l.deletedAt.isNull(),
          ))
          .write(
            LecturesCompanion(
              status: const Value('pending'),
              jobId: const Value(null),
              errorCode: const Value(null),
              updatedAt: Value(_clock()),
              dirty: const Value(true),
            ),
          );
}

/// For a "Retry" button: `ref.read(lectureRetryProvider).retryLecture(id)`.
final lectureRetryProvider = Provider<LectureRetry>(
  (ref) => LectureRetry(ref.watch(appDatabaseProvider)),
);
