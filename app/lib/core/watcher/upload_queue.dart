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

/// Uploads `pending` lectures that have a file on this device to the worker and follows their
/// jobs until the results are stored (issue #14).
///
/// - Runs [concurrency] lectures at a time, in course and lecture order.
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
    DateTime Function()? clock,
  }) : _db = db, // ignore: prefer_initializing_formals
       _sink = sink, // ignore: prefer_initializing_formals
       _canUpload = canUpload, // ignore: prefer_initializing_formals
       _clock = clock ?? DateTime.now {
    _processor = processor(_QueueSink(this));
  }

  final AppDatabase _db;
  final ProcessedLectureSink _sink;
  final FutureOr<bool> Function() _canUpload;
  final DateTime Function() _clock;
  late final LectureProcessor _processor;

  /// Moodle courses chosen for processing; without it every course is processed.
  final ProcessingSelection? selection;

  final int concurrency;
  final Duration retryInterval;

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
    _disposed = true;
    _retry?.cancel();
    await _changes?.cancel();
    await _selectionChanges?.cancel();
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
    final result = <({LectureRow lecture, SourceFileRow file})>[];
    for (final row in await query.get()) {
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
    if (error.code == 'not_found') {
      // The worker lost the job: upload again.
      await (_db.update(_db.lectures)..where(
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
      return;
    }
    await _sink.lectureFailed(lectureId, error);
  }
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
