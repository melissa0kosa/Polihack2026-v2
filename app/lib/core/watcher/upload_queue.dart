import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../db/database.dart';
import '../db/drift_lecture_sink.dart';
import '../models/note.dart';
import '../models/quiz.dart';
import '../storage/lecture_file_uploader.dart';
import '../worker_client/lecture_processor.dart';
import '../worker_client/worker_models.dart';
import '../worker_client/worker_providers.dart';
import 'lecture_files.dart';
import 'processing_selection.dart';

/// Worker error codes that mean "try again later", not "this file failed".
const transientErrorCodes = {'network_error', 'timeout', 'unauthorized'};

/// Worker failures that mean "the AI quota is used up", not "this lecture failed" (#117).
///
/// Since contract v5 the worker says `quota_exceeded`, with `retry_at` (#154). Older workers
/// say `generation_failed`, and only the message tells them apart. Daily quotas ("... used
/// up; try tomorrow") reset once a day, per-minute limits ("quota reached; try later",
/// "rate limited") within minutes.
enum QuotaError {
  daily,
  shortTerm;

  /// A `retry_at` further away than this is a daily quota.
  static const _shortLimit = Duration(hours: 1);

  /// [now] is used to tell a daily from a short `retry_at`.
  static QuotaError? of(WorkerException error, {DateTime? now}) {
    final message = error.message.toLowerCase();
    final dailyWords =
        message.contains('daily') || message.contains('tomorrow');
    if (error.code == 'quota_exceeded') {
      // A retry_at already past says nothing about the kind of limit: use the message.
      final wait = error.retryAt?.difference(now ?? DateTime.now());
      if (wait != null && wait > Duration.zero) {
        return wait > _shortLimit ? daily : shortTerm;
      }
      return dailyWords ? daily : shortTerm;
    }
    if (error.code != 'generation_failed') return null;
    if (!message.contains('quota') && !message.contains('rate limit')) {
      return null;
    }
    return dailyWords ? daily : shortTerm;
  }
}

/// Why and until when the upload queue is paused (#126): for a "processing resumes at ..."
/// banner. [until] is in local time.
@immutable
class QueuePause {
  const QueuePause({required this.until, required this.reason});

  final DateTime until;
  final QuotaError reason;

  Map<String, Object?> toJson() => {
    'until': until.toUtc().toIso8601String(),
    'reason': reason.name,
  };

  /// Null for anything unreadable.
  static QueuePause? fromJson(Object? json) {
    if (json is! Map) return null;
    final until = DateTime.tryParse('${json['until']}');
    final reason = QuotaError.values.asNameMap()[json['reason']];
    if (until == null || reason == null) return null;
    return QueuePause(until: until.toLocal(), reason: reason);
  }

  @override
  bool operator ==(Object other) =>
      other is QueuePause &&
      other.until.isAtSameMomentAs(until) &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(until.millisecondsSinceEpoch, reason);

  @override
  String toString() => 'QueuePause(${reason.name} until $until)';
}

/// Uploads `pending` lectures that have a file on this device to the worker and follows their
/// jobs until the results are stored (issue #14).
///
/// - Runs [concurrency] lectures at a time and starts the next when one finishes. The order
///   (#117): lectures the student opened ([prioritize]) first, then lectures by the date of
///   their next unfinished study-plan task, then the rest in course and lecture order. So a
///   bulk import does not spend the daily AI quota on lectures needed weeks from now.
/// - When a job fails because the AI quota is used up, the lecture goes back to `pending` and
///   the queue pauses ([pause]): until [dailyQuotaReset] for a daily quota, for
///   [shortQuotaPause] for a per-minute limit. With a [pauseDirectory] the pause is saved
///   there and survives a restart, so a restart does not waste uploads on a used-up quota.
/// - On start it first resumes lectures that are `queued` / `processing` with a job id (the
///   app was closed while the worker was busy).
/// - Network problems and a missing sign-in leave the lecture as it is; it is retried after
///   [retryInterval] or when the lecture list changes. Real failures (corrupt file, …) end in
///   `failed` through the sink.
/// - A job the worker no longer knows (`not_found`, e.g. the worker restarted) sends the lecture
///   back to `pending`, so it is uploaded again.
/// - Which file (contracts §2.2): any live source file of the lecture with a copy on this
///   device, the lecture's own `source_file_id` first. When there is none but one is in the
///   cloud (`storage_path`), [cloudCopy] downloads it first (#188). Only lectures unchanged
///   for [cloudGrace] take that path, so the device that just found the file uploads it
///   from its own copy instead of two devices racing for the same lecture.
class LectureUploadQueue {
  LectureUploadQueue({
    required AppDatabase db,
    required LectureProcessor Function(ProcessedLectureSink sink) processor,
    required ProcessedLectureSink sink,
    required FutureOr<bool> Function() canUpload,
    this.selection,
    Future<String> Function(String lectureId)? cloudCopy,
    this.cloudGrace = const Duration(minutes: 10),
    this.concurrency = 2,
    this.retryInterval = const Duration(minutes: 1),
    this.shortQuotaPause = const Duration(minutes: 10),
    DateTime Function(DateTime now)? dailyQuotaReset,
    Future<Directory> Function()? pauseDirectory,
    DateTime Function()? clock,
  }) : _db = db, // ignore: prefer_initializing_formals
       _sink = sink, // ignore: prefer_initializing_formals
       _canUpload = canUpload, // ignore: prefer_initializing_formals
       _cloudCopy = cloudCopy, // ignore: prefer_initializing_formals
       _clock = clock ?? DateTime.now,
       _dailyQuotaReset = dailyQuotaReset ?? nextGeminiQuotaReset,
       // ignore: prefer_initializing_formals
       _pauseDirectory = pauseDirectory {
    _processor = processor(_QueueSink(this));
  }

  final AppDatabase _db;
  final ProcessedLectureSink _sink;
  final FutureOr<bool> Function() _canUpload;

  /// A local path to the lecture's cloud copy, downloaded if needed; throws when it can't.
  final Future<String> Function(String lectureId)? _cloudCopy;

  /// How long a pending lecture must be unchanged before it is processed from a cloud copy.
  final Duration cloudGrace;
  final DateTime Function() _clock;
  final DateTime Function(DateTime now) _dailyQuotaReset;
  final Future<Directory> Function()? _pauseDirectory;
  late final LectureProcessor _processor;

  /// Moodle courses chosen for processing; without it every course is processed.
  final ProcessingSelection? selection;

  final int concurrency;
  final Duration retryInterval;

  /// How long to wait after a per-minute quota error.
  final Duration shortQuotaPause;

  /// Set while the AI quota is used up: no new uploads until [QueuePause.until]. Running jobs
  /// continue. Cleared at the first check after it ends (at most [retryInterval] later).
  ValueListenable<QueuePause?> get pause => _pause;
  final _pause = ValueNotifier<QueuePause?>(null);

  /// [pause] now and after every change, for a provider.
  Stream<QueuePause?> watchPause() {
    late final StreamController<QueuePause?> controller;
    void push() {
      if (!controller.isClosed) controller.add(_pause.value);
    }

    controller = StreamController(
      onListen: () {
        push();
        if (!_disposed) _pause.addListener(push);
      },
      onCancel: () {
        if (!_disposed) _pause.removeListener(push);
      },
    );
    return controller.stream;
  }

  /// Pause file writes, one after another; [dispose] waits for them.
  Future<void> _saving = Future.value();

  /// Loads a saved pause before the first upload.
  late final Future<void> _pauseLoaded = _loadPause();

  /// Lectures the student opened, most recent first: they jump the queue.
  final _priority = <String>[];

  /// Lectures being uploaded or followed right now.
  final _active = <String>{};

  /// Lectures whose last attempt hit a transient error, until the next retry tick.
  final _waiting = <String>{};

  StreamSubscription<void>? _changes;
  StreamSubscription<Set<String>>? _selectionChanges;
  StreamSubscription<List<LectureRow>>? _quotaFailures;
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
    // Lectures stored as failed with quota_exceeded (by the worker, through sync, or by an
    // app version before #154) are not the file's fault: back to the queue (contracts §3.6).
    _quotaFailures =
        (_db.select(_db.lectures)..where(
              (l) =>
                  l.status.equals('failed') &
                  l.errorCode.equals('quota_exceeded') &
                  l.deletedAt.isNull(),
            ))
            .watch()
            .listen((rows) {
              if (rows.isNotEmpty) unawaited(_requeue(rows));
            }, onError: (Object e) => debugPrint('Queue: $e'));
    _retry = Timer.periodic(retryInterval, (_) {
      _waiting.clear();
      kick();
    });
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _retry?.cancel();
    await _changes?.cancel();
    await _selectionChanges?.cancel();
    await _quotaFailures?.cancel();
    if (_started) await _pauseLoaded;
    await _saving;
    _pause.dispose();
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
        await _pauseLoaded;
        if (_paused) return;
        if (!await _canUpload()) return;
        final free = concurrency - _active.length;
        if (free <= 0) return;
        for (final next in await _nextPending(free)) {
          _active.add(next.lecture.id);
          unawaited(
            _upload(next.lecture, next.file, fromCloud: next.fromCloud),
          );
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
    final current = _pause.value;
    if (current == null) return false;
    if (_clock().isBefore(current.until)) return true;
    _pause.value = null;
    _queueSave();
    return false;
  }

  void _pauseUntil(DateTime until, QuotaError reason) {
    if (_disposed) return;
    final current = _pause.value;
    if (current != null && !until.isAfter(current.until)) return;
    _pause.value = QueuePause(until: until.toLocal(), reason: reason);
    _queueSave();
  }

  void _queueSave() => _saving = _saving.then((_) => _savePause());

  Future<File?> get _pauseFile async {
    final directory = _pauseDirectory;
    if (directory == null) return null;
    return File(
      '${(await directory()).path}${Platform.pathSeparator}processing_pause.json',
    );
  }

  Future<void> _loadPause() async {
    try {
      final file = await _pauseFile;
      if (file == null || !await file.exists()) return;
      final saved = QueuePause.fromJson(jsonDecode(await file.readAsString()));
      if (_disposed || saved == null || _pause.value != null) return;
      if (_clock().isBefore(saved.until)) _pause.value = saved;
    } catch (e) {
      debugPrint('Queue: saved pause unreadable, ignored: $e');
    }
  }

  /// Writes the current pause, or removes the file when there is none.
  Future<void> _savePause() async {
    try {
      final file = await _pauseFile;
      if (file == null) return;
      final current = _pause.value;
      if (current == null) {
        if (await file.exists()) await file.delete();
        return;
      }
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(current.toJson()));
    } catch (e) {
      debugPrint('Queue: could not save the pause: $e');
    }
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

  /// Live source files of [lectureIds], by lecture.
  Future<Map<String, List<SourceFileRow>>> _filesOf(
    Iterable<String> lectureIds,
  ) async {
    final files = await (_db.select(
      _db.sourceFiles,
    )..where((f) => f.lectureId.isIn(lectureIds) & f.deletedAt.isNull())).get();
    final byLecture = <String, List<SourceFileRow>>{};
    for (final f in files) {
      (byLecture[f.lectureId!] ??= []).add(f);
    }
    return byLecture;
  }

  /// `course|name without extension` of every lecture being uploaded or processed now.
  Future<Set<String>> _busyNames() async {
    final busy =
        await (_db.select(_db.lectures)..where(
              (l) =>
                  l.deletedAt.isNull() &
                  (l.status.isIn(const ['queued', 'processing']) |
                      l.id.isIn(_active)),
            ))
            .get();
    final files = await _filesOf([for (final l in busy) l.id]);
    return {
      for (final lecture in busy)
        for (final file in files[lecture.id] ?? const <SourceFileRow>[])
          _sameNameKey(lecture.courseId, file.fileName),
    };
  }

  static String _sameNameKey(String courseId, String fileName) {
    final name = fileName.trim().toLowerCase();
    final dot = name.lastIndexOf('.');
    return '$courseId|${dot > 0 ? name.substring(0, dot) : name}';
  }

  /// The file to upload [lecture] from: a local copy (its own source file first), else one in
  /// the cloud when [_cloudCopy] is set and the lecture has been quiet for [cloudGrace].
  ({SourceFileRow file, bool fromCloud})? _fileFor(
    LectureRow lecture,
    List<SourceFileRow> files,
  ) {
    final ordered = [
      ...files.where((f) => f.id == lecture.sourceFileId),
      ...files.where((f) => f.id != lecture.sourceFileId),
    ];
    for (final f in ordered) {
      final path = f.localPath;
      if (path != null && File(path).existsSync()) {
        return (file: f, fromCloud: false);
      }
    }
    if (_cloudCopy == null) return null;
    if (_clock().toUtc().difference(lecture.updatedAt.toUtc()) < cloudGrace) {
      return null;
    }
    final stored = ordered.where((f) => f.storagePath != null).firstOrNull;
    return stored == null ? null : (file: stored, fromCloud: true);
  }

  Future<List<({LectureRow lecture, SourceFileRow file, bool fromCloud})>>
  _nextPending(int limit) async {
    final query =
        _db.select(_db.lectures).join([
            leftOuterJoin(
              _db.courses,
              _db.courses.id.equalsExp(_db.lectures.courseId),
            ),
          ])
          ..where(
            _db.lectures.status.equals('pending') &
                _db.lectures.deletedAt.isNull(),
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
    final files = await _filesOf(rank.keys);
    final busy = await _busyNames();
    final result =
        <({LectureRow lecture, SourceFileRow file, bool fromCloud})>[];
    for (final row in rows) {
      final lecture = row.readTable(_db.lectures);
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
      // Files from another device that are not in the cloud, or deleted since: nothing to
      // upload here.
      final source = _fileFor(lecture, files[lecture.id] ?? const []);
      if (source == null) continue;
      // `Curs 3.pptx` waits while `Curs 3.pdf` of the same course is being processed, so the
      // worker can compare it with the finished one (contracts §2.2).
      final name = _sameNameKey(lecture.courseId, source.file.fileName);
      if (!busy.add(name)) continue;
      result.add((
        lecture: lecture,
        file: source.file,
        fromCloud: source.fromCloud,
      ));
      if (result.length == limit) break;
    }
    return result;
  }

  Future<void> _upload(
    LectureRow lecture,
    SourceFileRow chosen, {
    required bool fromCloud,
  }) async {
    _priority.remove(lecture.id);
    var file = chosen;
    try {
      final String path;
      if (fromCloud) {
        try {
          path = await _cloudCopy!(lecture.id);
          // The download is named after its sha256: use that source file's name, so the
          // worker gets the right extension when a lecture has several files.
          final name = fileNameOf(path);
          final files = await _filesOf([lecture.id]);
          file =
              files[lecture.id]
                  ?.where(
                    (f) => name == f.sha256 || name.startsWith('${f.sha256}.'),
                  )
                  .firstOrNull ??
              file;
        } catch (e) {
          // Offline or signed out: try again at the next retry tick.
          debugPrint('Queue: no cloud copy of ${lecture.id} yet: $e');
          _waiting.add(lecture.id);
          return;
        }
      } else {
        path = file.localPath!;
      }
      if (_disposed) return;
      if (file.id != lecture.sourceFileId) await _useSource(lecture, file);
      await _processor.process(
        filePath: path,
        fileName: file.fileName,
        metadata: UploadMetadata(
          lectureId: lecture.id,
          courseId: lecture.courseId,
          title: lecture.title,
          orderIndex: lecture.orderIndex,
          outputLanguage: lecture.outputLanguage,
          compareLectureIds: await _compareWith(lecture),
        ),
      );
    } finally {
      _active.remove(lecture.id);
      kick();
    }
  }

  /// The course's other live, ready lectures, for the worker's duplicate check (contracts
  /// §3.3). Lectures still in progress are not compared: the same-name rule in [_nextPending]
  /// keeps a PPTX and its PDF export apart until the first one is ready.
  Future<List<String>> _compareWith(LectureRow lecture) async {
    final rows =
        await (_db.selectOnly(_db.lectures)
              ..addColumns([_db.lectures.id])
              ..where(
                _db.lectures.courseId.equals(lecture.courseId) &
                    _db.lectures.id.equals(lecture.id).not() &
                    _db.lectures.status.equals('ready') &
                    _db.lectures.deletedAt.isNull(),
              )
              ..orderBy([OrderingTerm(expression: _db.lectures.orderIndex)])
              ..limit(UploadMetadata.maxCompareLectureIds))
            .map((r) => r.read(_db.lectures.id)!)
            .get();
    return rows;
  }

  /// `source_file_id` is the file the lecture was last processed from (contracts §2.2).
  Future<void> _useSource(LectureRow lecture, SourceFileRow file) =>
      (_db.update(
            _db.lectures,
          )..where((l) => l.id.equals(lecture.id) & l.status.equals('pending')))
          .write(
            LecturesCompanion(
              sourceFileId: Value(file.id),
              updatedAt: Value(_clock().toUtc()),
              dirty: const Value(true),
            ),
          );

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
    final now = _clock();
    final quota = QuotaError.of(error, now: now);
    if (quota != null) {
      // Not the lecture's fault: wait for the quota, then upload it again. The worker's
      // retry_at wins; without it (older workers) the queue estimates the reset.
      final retryAt = error.retryAt;
      _pauseUntil(
        retryAt != null && retryAt.isAfter(now)
            ? retryAt
            : switch (quota) {
                QuotaError.daily => _dailyQuotaReset(now),
                QuotaError.shortTerm => now.add(shortQuotaPause),
              },
        quota,
      );
      debugPrint('Queue: AI quota used up: ${_pause.value}');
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

  Future<void> _requeue(List<LectureRow> lectures) async {
    try {
      await (_db.update(_db.lectures)..where(
            (l) =>
                l.id.isIn(lectures.map((l) => l.id)) &
                l.status.equals('failed') &
                l.errorCode.equals('quota_exceeded'),
          ))
          .write(
            LecturesCompanion(
              status: const Value('pending'),
              errorCode: const Value(null),
              updatedAt: Value(_clock().toUtc()),
              dirty: const Value(true),
            ),
          );
    } catch (e) {
      debugPrint('Queue: could not requeue quota failures: $e');
    }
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

  @override
  Future<void> lectureDuplicate(String lectureId, String duplicateOf) =>
      _sink.lectureDuplicate(lectureId, duplicateOf);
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
    cloudCopy: ref.watch(lectureFileUploaderProvider).openLectureFile,
    pauseDirectory: getApplicationSupportDirectory,
  )..start();
  ref.onDispose(queue.dispose);
  return queue;
});

/// Set while lecture processing waits for the AI quota (#126), e.g. for a banner:
/// `ref.watch(processingPauseProvider).value` -> "resumes at ${pause.until}".
final processingPauseProvider = StreamProvider<QueuePause?>(
  (ref) => ref.watch(lectureUploadQueueProvider).watchPause(),
);
