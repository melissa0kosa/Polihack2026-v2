import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/database.dart';

/// What this account has done in Sparq, from the local database (#299).
class UsageStats {
  const UsageStats({
    required this.lecturesReady,
    required this.lecturesWaiting,
    required this.flashcards,
    required this.reviewsThisWeek,
    required this.quizzesTaken,
    required this.minutesThisWeek,
  });

  /// Lectures processed into notes, cards and quizzes.
  final int lecturesReady;

  /// Lectures not processed yet (pending, queued or processing).
  final int lecturesWaiting;
  final int flashcards;

  /// Flashcard reviews in the last 7 days.
  final int reviewsThisWeek;

  /// Finished quizzes, all time.
  final int quizzesTaken;

  /// Study time measured on plan tasks done in the last 7 days.
  final int minutesThisWeek;
}

/// Reads [UsageStats]; [now] is injectable for tests.
Future<UsageStats> readUsageStats(AppDatabase db, {DateTime? now}) async {
  final weekAgo = (now ?? DateTime.now()).subtract(const Duration(days: 7));

  Future<int> count<T extends HasResultSet, R>(
    ResultSetImplementation<T, R> table,
    Expression<bool> where,
  ) async {
    final n = countAll(filter: where);
    final row = await (db.selectOnly(table)..addColumns([n])).getSingle();
    return row.read(n) ?? 0;
  }

  final l = db.lectures;
  final ready = await count(l, l.deletedAt.isNull() & l.status.equals('ready'));
  final waiting = await count(
    l,
    l.deletedAt.isNull() & l.status.isIn(['pending', 'queued', 'processing']),
  );
  final cards = await count(db.flashcards, db.flashcards.deletedAt.isNull());
  final r = db.reviewLogs;
  final reviews = await count(
    r,
    r.deletedAt.isNull() & r.reviewedAt.isBiggerOrEqualValue(weekAgo),
  );
  final q = db.quizAttempts;
  final quizzes = await count(
    q,
    q.deletedAt.isNull() & q.finishedAt.isNotNull(),
  );

  final t = db.studyTasks;
  final minutes = t.actualMinutes.sum();
  final row =
      await (db.selectOnly(t)
            ..addColumns([minutes])
            ..where(
              t.deletedAt.isNull() & t.doneAt.isBiggerOrEqualValue(weekAgo),
            ))
          .getSingle();

  return UsageStats(
    lecturesReady: ready,
    lecturesWaiting: waiting,
    flashcards: cards,
    reviewsThisWeek: reviews,
    quizzesTaken: quizzes,
    minutesThisWeek: row.read(minutes) ?? 0,
  );
}

/// [UsageStats], read again when any of its tables change.
final usageStatsProvider = StreamProvider<UsageStats>((ref) async* {
  final db = ref.watch(appDatabaseProvider);
  yield await readUsageStats(db);
  await for (final _ in db.tableUpdates(
    TableUpdateQuery.onAllTables([
      db.lectures,
      db.flashcards,
      db.reviewLogs,
      db.quizAttempts,
      db.studyTasks,
    ]),
  )) {
    yield await readUsageStats(db);
  }
});
