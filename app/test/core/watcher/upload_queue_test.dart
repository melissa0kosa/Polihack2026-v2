import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/drift_lecture_sink.dart';
import 'package:study_app/core/watcher/upload_queue.dart';
import 'package:study_app/core/worker_client/lecture_processor.dart';
import 'package:study_app/core/worker_client/worker_client.dart';
import 'package:study_app/core/worker_client/worker_models.dart';

/// Records calls; each upload finishes when the test says so.
class FakeProcessor extends LectureProcessor {
  FakeProcessor(ProcessedLectureSink sink)
    : super(
        client: WorkerClient(baseUrl: 'http://worker', accessToken: () => null),
        sink: sink,
      );

  final uploads = <UploadMetadata>[];
  final filePaths = <String>[];
  final resumed = <String>[];
  final _done = <String, Completer<void>>{};

  /// What a finished upload reports: null = queued fine, otherwise this failure.
  WorkerException? failWith;

  void finish(String lectureId) => _done[lectureId]?.complete();

  @override
  Future<bool> process({
    required String filePath,
    required String fileName,
    required UploadMetadata metadata,
  }) async {
    uploads.add(metadata);
    filePaths.add(filePath);
    final done = _done[metadata.lectureId] = Completer();
    await done.future;
    final error = failWith;
    if (error != null) {
      await sink.lectureFailed(metadata.lectureId, error);
      return false;
    }
    await sink.lectureQueued(metadata.lectureId, 'job-${metadata.lectureId}');
    return true;
  }

  @override
  Future<bool> resume({
    required String lectureId,
    required String jobId,
  }) async {
    resumed.add(lectureId);
    final error = failWith;
    if (error != null) await sink.lectureFailed(lectureId, error);
    return error == null;
  }
}

void main() {
  late Directory dir;
  late AppDatabase db;
  late FakeProcessor processor;
  late LectureUploadQueue queue;
  var signedIn = true;

  LectureUploadQueue create({int concurrency = 2}) => LectureUploadQueue(
    db: db,
    processor: (sink) => processor = FakeProcessor(sink),
    sink: DriftLectureSink(db),
    canUpload: () => signedIn,
    concurrency: concurrency,
    retryInterval: const Duration(milliseconds: 150),
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('queue_test');
    db = AppDatabase(NativeDatabase.memory());
    signedIn = true;
    queue = create();
  });

  tearDown(() async {
    await queue.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> lecture(
    String id, {
    int order = 0,
    String status = 'pending',
    String? jobId,
    bool file = true,
    bool localPath = true,
  }) async {
    final path = '${dir.path}${Platform.pathSeparator}$id.pdf';
    if (file) File(path).writeAsStringSync(id);
    await db
        .into(db.sourceFiles)
        .insert(
          SourceFilesCompanion.insert(
            id: 'sf-$id',
            courseId: 'c1',
            lectureId: Value(id),
            origin: 'folder',
            fileName: '$id.pdf',
            mimeType: 'application/pdf',
            sizeBytes: 2,
            sha256: id,
            localPath: Value(localPath ? path : null),
            fileModifiedAt: DateTime.utc(2026),
          ),
        );
    await db
        .into(db.lectures)
        .insert(
          LecturesCompanion.insert(
            id: id,
            courseId: 'c1',
            sourceFileId: 'sf-$id',
            title: 'Title $id',
            orderIndex: Value(order),
            outputLanguage: 'ro',
            status: Value(status),
            jobId: Value(jobId),
          ),
        );
  }

  Future<LectureRow> row(String id) =>
      (db.select(db.lectures)..where((l) => l.id.equals(id))).getSingle();

  Future<void> tick([int ms = 60]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test(
    'a pending lecture is uploaded with its metadata and becomes queued',
    () async {
      await lecture('l1', order: 3);
      queue.start();
      await tick();

      final meta = processor.uploads.single;
      expect(meta.lectureId, 'l1');
      expect(meta.courseId, 'c1');
      expect(meta.title, 'Title l1');
      expect(meta.orderIndex, 3);
      expect(meta.outputLanguage, 'ro');
      expect(processor.filePaths.single, endsWith('l1.pdf'));

      processor.finish('l1');
      await tick();
      final l = await row('l1');
      expect(l.status, 'queued');
      expect(l.jobId, 'job-l1');
      expect(queue.active, isEmpty);
    },
  );

  test('at most [concurrency] lectures at a time, in lecture order', () async {
    await lecture('c', order: 2);
    await lecture('a', order: 0);
    await lecture('b', order: 1);
    queue.start();
    await tick();
    expect(processor.uploads.map((m) => m.lectureId), ['a', 'b']);

    processor.finish('a');
    await tick();
    expect(processor.uploads.map((m) => m.lectureId), ['a', 'b', 'c']);
  });

  test('new pending lectures are picked up as they appear', () async {
    queue.start();
    await tick();
    expect(processor.uploads, isEmpty);
    await lecture('l1');
    await tick();
    expect(processor.uploads.single.lectureId, 'l1');
  });

  test('lectures without a file on this device are skipped', () async {
    await lecture('elsewhere', localPath: false);
    await lecture('deleted', file: false);
    await lecture('ready', status: 'ready');
    queue.start();
    await tick();
    expect(processor.uploads, isEmpty);
  });

  test(
    'nothing is uploaded while signed out; it starts after signing in',
    () async {
      signedIn = false;
      await lecture('l1');
      queue.start();
      await tick();
      expect(processor.uploads, isEmpty);

      signedIn = true;
      await tick(250); // retry tick
      expect(processor.uploads.single.lectureId, 'l1');
    },
  );

  test('a network error keeps the lecture pending and retries later', () async {
    await lecture('l1');
    queue.start();
    await tick();
    processor.failWith = const WorkerException('network_error', 'offline');
    processor.finish('l1');
    await tick();
    expect((await row('l1')).status, 'pending');
    expect(processor.uploads, hasLength(1), reason: 'no hot retry loop');

    processor.failWith = null;
    await tick(250);
    expect(processor.uploads, hasLength(2));
  });

  test('a real failure marks the lecture failed', () async {
    await lecture('l1');
    queue.start();
    await tick();
    processor.failWith = const WorkerException(
      'extraction_failed',
      'Corrupt PDF',
    );
    processor.finish('l1');
    await tick();
    final l = await row('l1');
    expect(l.status, 'failed');
    expect(l.errorCode, 'extraction_failed');
    await tick(250);
    expect(
      processor.uploads,
      hasLength(1),
      reason: 'failed lectures are not retried',
    );
  });

  test('on start, running jobs are resumed', () async {
    await lecture('q', status: 'queued', jobId: 'j1');
    await lecture('p', status: 'processing', jobId: 'j2');
    await lecture('nojob', status: 'queued');
    queue.start();
    await tick();
    expect(processor.resumed, unorderedEquals(['q', 'p']));
    expect(processor.uploads, isEmpty);
  });

  test('a job the worker lost is uploaded again', () async {
    await lecture('l1', status: 'processing', jobId: 'gone');
    processor.failWith = const WorkerException('not_found', 'Unknown job');
    queue.start();
    await tick();
    final l = await row('l1');
    expect(l.status, 'pending');
    expect(l.dirty, isTrue);

    processor.failWith = null;
    await tick();
    expect(processor.uploads.single.lectureId, 'l1');
  });

  test('dispose stops the queue', () async {
    queue.start();
    await queue.dispose();
    await lecture('l1');
    await tick(250);
    expect(processor.uploads, isEmpty);
  });
}
