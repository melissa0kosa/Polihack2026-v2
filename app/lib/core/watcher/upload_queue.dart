import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/database.dart';
import '../db/drift_lecture_sink.dart';
import '../models/note.dart';
import '../models/quiz.dart';
import '../worker_client/lecture_processor.dart';
import '../worker_client/worker_models.dart';
import '../worker_client/worker_providers.dart';
import 'processing_selection.dart';

/// Worker error codes that mean "try again later", not "this file failed".
const transientErrorCodes = {'network_error', 'timeout', 'unauthorized'};

/// Worker failures that mean "the AI quota is used up", not "this lecture failed" (#117).
///
/// The worker reports them as `generation_failed`; only the message tells them apart. Daily
/// quotas ("... used up; try tomorrow") reset once a day, per-minute limits ("quota reached;
/// try later", "rate limited") within minutes.
enum QuotaError {
  daily,
  shortTerm;

  static QuotaError? of(WorkerException error) {
    if (error.code != 'generation_failed') return null;
    final message = error.message.toLowerCase();
    if (!message.contains('quota') && !message.contains('rate limit')) {
      return null;
    }
    return message.contains('daily') || message.contains('tomorrow')
        ? daily
        : shortTerm;
  }
}

/// Uploads `pending` lectures that have a file on this device to the worker and follows their
/// jobs until the results are stored (issue #14).
///
/// - Runs [concurrency] lectures at a time and starts the next when one finishes. The order
///   (#117): lectures the student opened ([prioritize]) first, then lectures by the date of
///   their next unfinished study-plan task, then the rest in course and lecture order. So a
///   bulk import does not spend the daily AI quota on lectures needed weeks from now.
/// - When a job fails because the AI quota is used up, the lecture goes back to `pending` and
///   the queue pauses ([pausedUntil]): until [dailyQuotaReset] for a daily quota, for
///   [shortQuotaPause] for a per-minute limit.
/// - On start it first resumes lectures that are `queued` / `processing` with a job id (the
///   app was closed while the worker was busy).
/// - Network problems and a missing sign-in leave the lecture as it is; it is retried after
///   [retryInterval] or when the lecture list changes. Real failures (corrupt file, …) end in
///   `failed` through the sink.
/// - A job the worker no longer knows (`not_found`, e.g. the worker restarted) sends the lecture
///   back to `pending`, so it is uploaded again.
class LectureUploadQueue {
  LectureUploadQueue({
    required AppDatabase db,
    required LectureProcessor Function(ProcessedLectureSink sink) processor,
    required ProcessedLectureSink sink,
    required FutureOr<bool> Function() canUpload,
    this.selection,
    this.concurrency = 2,
    this.retryInterval = const Duration(minutes: 1),
    this.shortQuotaPause = const Duration(minutes: 10),
    DateTime Function(DateTime now)? dailyQuotaReset,
    DateTime Function()? clock,
  }) : _db = db, // ignore: prefer_initializing_formals
       _sink = sink, // ignore: prefer_initializing_formals
       _canUpload = canUpload, // ignore: prefer_initializing_formals
       _clock = clock ?? DateTime.now,
       _dailyQuotaReset = dailyQuotaReset ?? nextGeminiQuotaReset {
    _processor = processor(_QueueSink(this));
  }

  final AppDatabase _db;
  final ProcessedLectureSink _sink;
  final FutureOr<bool> Function() _canUpload;
  final DateTime Function() _clock;
  final DateTime Function(DateTime now) _dailyQuotaReset;
  late final LectureProcessor _processor;

  /// Moodle courses chosen for processing; without it every course is processed.
  final ProcessingSelection? selection;

  final int concurrency;
  final Duration retryInterval;

  /// How long to wait after a per-minute quota error.
  final Duration shortQuotaPause;

  /// Set while the AI quota is used up: no new uploads until then. Running jobs continue. For
  /// a "processing resumes at ..." hint.
  ValueListenable<DateTime?> get pausedUntil => _pausedUntil;
  final _pausedUntil = ValueNotifier<DateTime?>(null);

  /// Lectures the student opened, most recent first: they jump the queue.
  final _priority = <String>[];

  /// Lectures being uploaded or followed right now.
  final _active = <String>{};

  /// Lectures whose last attempt hit a transient error, until the next retry tick.
  final _waiting = <String>{};

  StreamSubscription<void>? _changes;
  StreamSubscription<Set<String>>? _selectionChanges;
  Timer? _retry;
  bool _started = false;
  bool _disposed = false;
  bool _pumping = false;
  bool _pumpAgain = false;

  /// Lectures being handled right now (for tests and a progress indicator).
  Set<String> get active => Set.unmodifiable(_active);

  void start() {
    if (_started || _disposed) return;
    _started = true;
    unawaited(_resumeRunning());
    _changes =
        (_db.select(_db.lectures)
              ..where((l) => l.status.equals('pending') & l.deletedAt.isNull()))
            .watch()
            .listen(
              (_) => kick(),
              onError: (Object e) => debugPrint('Queue: $e'),
            );
    _selectionChanges = selection?.watch().listen((_) => kick());
    _retry = Timer.periodic(retryInterval, (_) {
      _waiting.clear();
      kick();
    });
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _retry?.cancel();
    _pausedUntil.dispose();
    await _changes?.cancel();
    await _selectionChanges?.cancel();
  }

  /// Uploads [lectureId] before every other pending lecture, e.g. when the student opens a
  /// lecture that is not processed yet. It waits for a free slot; running jobs are not
  /// stopped. Does nothing for lectures that are not pending.
  void prioritize(String lectureId) {
    if (_disposed) return;
    _priority
      ..remove(lectureId)
      ..insert(0, lectureId);
    if (_priority.length > 20) _priority.removeLast();
    kick();
  }

  /// Looks for work now.
  void kick() {
    if (!_started || _disposed) return;
    if (_pumping) {
      _pumpAgain = true;
      return;
    }
    unawaited(_pump());
  }

  Future<void> _pump() async {
    _pumping = true;
    try {
      do {
        _pumpAgain = false;
        if (_paused) return;
        if (!await _canUpload()) return;
        final free = concurrency - _active.length;
        if (free <= 0) return;
        for (final next in await _nextPending(free)) {
          _active.add(next.lecture.id);
          unawaited(_upload(next.lecture, next.file));
        }
      } while (_pumpAgain && !_disposed);
    } catch (e) {
      debugPrint('Queue: $e');
    } finally {
      _pumping = false;
    }
  }

  bool get _paused {
    if (_disposed) return true;
    final until = _pausedUntil.value;
    if (until == null) return false;
    if (_clock().isBefore(until)) return true;
    _pausedUntil.value = null;
    return false;
  }

  void _pauseUntil(DateTime until) {
    if (_disposed) return;
    final current = _pausedUntil.value;
    if (current == null || until.isAfter(current)) _pausedUntil.value = until;
  }

  /// Lecture id -> date (`YYYY-MM-DD`) of its first unfinished task in a live study plan.
  Future<Map<String, String>> _planDates() async {
    final query =
        _db.select(_db.studyTasks).join([
          innerJoin(
            _db.studyPlans,
            _db.studyPlans.id.equalsExp(_db.studyTasks.planId),
            useColumns: false,
          ),
        ])..where(
          _db.studyTasks.lectureId.isNotNull() &
              _db.studyTasks.doneAt.isNull() &
              _db.studyTasks.deletedAt.isNull() &
              _db.studyPlans.deletedAt.isNull(),
        );
    final dates = <String, String>{};
    for (final row in await query.get()) {
      final task = row.readTable(_db.studyTasks);
      final known = dates[task.lectureId!];
      if (known == null || task.date.compareTo(known) < 0) {
        dates[task.lectureId!] = task.date;
      }
    }
    return dates;
  }

  Future<List<({LectureRow lecture, SourceFileRow file})>> _nextPending(
    int limit,
  ) async {
    final query =
        _db.select(_db.lectures).join([
            innerJoin(
              _db.sourceFiles,
              _db.sourceFiles.id.equalsExp(_db.lectures.sourceFileId),
            ),
            leftOuterJoin(
              _db.courses,
              _db.courses.id.equalsExp(_db.lectures.courseId),
            ),
          ])
          ..where(
            _db.lectures.status.equals('pending') &
                _db.lectures.deletedAt.isNull() &
                _db.sourceFiles.localPath.isNotNull(),
          )
          ..orderBy([
            OrderingTerm(expression: _db.lectures.courseId),
            OrderingTerm(expression: _db.lectures.orderIndex),
          ]);
    final chosen = await selection?.load();
    final planDates = await _planDates();
    // Stable sort on top of the course / lecture order of the query.
    final rows = await query.get();
    final rank = <String, int>{
      for (final (i, row) in rows.indexed) row.readTable(_db.lectures).id: i,
    };
    int priorityOf(String id) {
      final i = _priority.indexOf(id);
      return i < 0 ? _priority.length : i;
    }

    rows.sort((a, b) {
      final x = a.readTable(_db.lectures).id;
      final y = b.readTable(_db.lectures).id;
      var c = priorityOf(x).compareTo(priorityOf(y));
      if (c != 0) return c;
      final dx = planDates[x], dy = planDates[y];
      if (dx != dy) {
        if (dx == null) return 1;
        if (dy == null) return -1;
        c = dx.compareTo(dy);
        if (c != 0) return c;
      }
      return rank[x]!.compareTo(rank[y]!);
    });
    final result = <({LectureRow lecture, SourceFileRow file})>[];
    for (final row in rows) {
      final lecture = row.readTable(_db.lectures);
      final file = row.readTable(_db.sourceFiles);
      final course = row.readTableOrNull(_db.courses);
      // Moodle courses wait until the student chooses them (#90).
      if (chosen != null &&
          course?.source == 'moodle' &&
          !chosen.contains(lecture.courseId)) {
        continue;
      }
      if (_active.contains(lecture.id) || _waiting.contains(lecture.id)) {
        continue;
      }
      // Files from another device, or deleted since: nothing to upload here.
      if (!File(file.localPath!).existsSync()) continue;
      result.add((lecture: lecture, file: file));
      if (result.length == limit) break;
    }
    return result;
  }

  Future<void> _upload(LectureRow lecture, SourceFileRow file) async {
    _priority.remove(lecture.id);
    try {
      await _processor.process(
        filePath: file.localPath!,
        fileName: file.fileName,
        metadata: UploadMetadata(
          lectureId: lecture.id,
          courseId: lecture.courseId,
          title: lecture.title,
          orderIndex: lecture.orderIndex,
          outputLanguage: lecture.outputLanguage,
        ),
      );
    } finally {
      _active.remove(lecture.id);
      kick();
    }
  }

  Future<void> _resumeRunning() async {
    try {
      final running =
          await (_db.select(_db.lectures)..where(
                (l) =>
                    l.status.isIn(['queued', 'processing']) &
                    l.jobId.isNotNull() &
                    l.deletedAt.isNull(),
              ))
              .get();
      for (final lecture in running) {
        if (_disposed || _active.contains(lecture.id)) continue;
        _active.add(lecture.id);
        unawaited(
          _processor
              .resume(lectureId: lecture.id, jobId: lecture.jobId!)
              .whenComplete(() {
                _active.remove(lecture.id);
                kick();
              }),
        );
      }
    } catch (e) {
      debugPrint('Queue: resume failed: $e');
    }
  }

  Future<void> _failed(String lectureId, WorkerException error) async {
    if (transientErrorCodes.contains(error.code)) {
      // Offline, worker down or signed out: keep the status and try later.
      _waiting.add(lectureId);
      return;
    }
    final quota = QuotaError.of(error);
    if (quota != null) {
      // Not the lecture's fault: wait for the quota, then upload it again.
      final now = _clock();
      _pauseUntil(switch (quota) {
        QuotaError.daily => _dailyQuotaReset(now),
        QuotaError.shortTerm => now.add(shortQuotaPause),
      });
      debugPrint('Queue: AI quota used up, paused until ${_pausedUntil.value}');
      await _backToPending(lectureId);
      return;
    }
    if (error.code == 'not_found') {
      // The worker lost the job: upload again.
      await _backToPending(lectureId);
      return;
    }
    await _sink.lectureFailed(lectureId, error);
  }

  Future<void> _backToPending(String lectureId) =>
      (_db.update(_db.lectures)..where(
            (l) =>
                l.id.equals(lectureId) &
                l.status.isIn(['queued', 'processing']),
          ))
          .write(
            LecturesCompanion(
              status: const Value('pending'),
              updatedAt: Value(_clock().toUtc()),
              dirty: const Value(true),
            ),
          );
}

/// When a used-up Gemini daily quota is available again: Gemini resets it at midnight Pacific
/// time, which is 07:00 or 08:00 UTC. Returns the next 08:00 UTC after [now], so the reset
/// has happened in both summer and winter time.
DateTime nextGeminiQuotaReset(DateTime now) {
  final utc = now.toUtc();
  var reset = DateTime.utc(utc.year, utc.month, utc.day, 8);
  if (!reset.isAfter(utc)) reset = reset.add(const Duration(days: 1));
  return reset;
}

/// Passes results to the real sink, but decides itself what a failure means.
class _QueueSink implements ProcessedLectureSink {
  _QueueSink(this._queue);

  final LectureUploadQueue _queue;
  ProcessedLectureSink get _sink => _queue._sink;

  @override
  Future<void> lectureQueued(String lectureId, String jobId) =>
      _sink.lectureQueued(lectureId, jobId);

  @override
  Future<void> lectureProgress(String lectureId, WorkerJob job) =>
      _sink.lectureProgress(lectureId, job);

  @override
  Future<void> lectureReady({
    required WorkerLectureInfo lecture,
    required Note note,
    required List<Map<String, Object?>> flashcards,
    required List<QuizQuestion> quiz,
  }) => _sink.lectureReady(
    lecture: lecture,
    note: note,
    flashcards: flashcards,
    quiz: quiz,
  );

  @override
  Future<void> lectureFailed(String lectureId, WorkerException error) =>
      _queue._failed(lectureId, error);
}

/// The upload queue, started when first read. Read it at app start.
final lectureUploadQueueProvider = Provider<LectureUploadQueue>((ref) {
  final client = ref.watch(workerClientProvider);
  final token = ref.watch(accessTokenProvider);
  final queue = LectureUploadQueue(
    db: ref.watch(appDatabaseProvider),
    processor: (sink) => LectureProcessor(client: client, sink: sink),
    sink: ref.watch(processedLectureSinkProvider),
    canUpload: () async => (await token()) != null,
    selection: ref.watch(processingSelectionProvider),
  )..start();
  ref.onDispose(queue.dispose);
  return queue;
});
