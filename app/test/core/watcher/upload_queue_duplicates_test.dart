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

/// Duplicate handling in the upload queue (contract v6, #140): `compare_lecture_ids`, the
/// PPTX/PDF same-name rule and the worker's `duplicate` result.

/// Records uploads; each finishes when the test says so, as queued or as a duplicate.
class _Processor extends LectureProcessor {
  _Processor(ProcessedLectureSink sink)
    : super(
        client: WorkerClient(baseUrl: 'http://worker', accessToken: () => null),
        sink: sink,
      );

  final uploads = <UploadMetadata>[];
  final _done = <String, Completer<String?>>{};

  /// Ends the upload of [lectureId]; with [duplicateOf] the worker reports a duplicate.
  void finish(String lectureId, {String? duplicateOf}) =>
      _done[lectureId]?.complete(duplicateOf);

  @override
  Future<bool> process({
    required String filePath,
    required String fileName,
    required UploadMetadata metadata,
  }) async {
    uploads.add(metadata);
    final duplicateOf = await (_done[metadata.lectureId] = Completer()).future;
    if (duplicateOf != null) {
      await sink.lectureDuplicate(metadata.lectureId, duplicateOf);
    } else {
      await sink.lectureQueued(metadata.lectureId, 'job-${metadata.lectureId}');
    }
    return true;
  }

  @override
  Future<bool> resume({
    required String lectureId,
    required String jobId,
  }) async => true;
}

void main() {
  late Directory dir;
  late AppDatabase db;
  late _Processor processor;
  late LectureUploadQueue queue;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('queue_dup_test');
    db = AppDatabase(NativeDatabase.memory());
    queue = LectureUploadQueue(
      db: db,
      processor: (sink) => processor = _Processor(sink),
      sink: DriftLectureSink(db),
      canUpload: () => true,
      concurrency: 3,
      retryInterval: const Duration(milliseconds: 150),
    );
  });

  tearDown(() async {
    await queue.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> lecture(
    String id, {
    String course = 'c1',
    String? fileName,
    int order = 0,
    String status = 'pending',
    DateTime? deletedAt,
  }) async {
    final name = fileName ?? '$id.pdf';
    final path = '${dir.path}${Platform.pathSeparator}$course-$id-$name';
    File(path).writeAsStringSync(id);
    await db
        .into(db.sourceFiles)
        .insert(
          SourceFilesCompanion.insert(
            id: 'sf-$id',
            courseId: course,
            lectureId: Value(id),
            origin: 'folder',
            fileName: name,
            mimeType: 'application/pdf',
            sizeBytes: 2,
            sha256: id,
            localPath: Value(path),
            fileModifiedAt: DateTime.utc(2026),
          ),
        );
    await db
        .into(db.lectures)
        .insert(
          LecturesCompanion.insert(
            id: id,
            courseId: course,
            sourceFileId: 'sf-$id',
            title: name,
            orderIndex: Value(order),
            outputLanguage: 'en',
            status: Value(status),
            deletedAt: Value(deletedAt),
          ),
        );
  }

  Future<void> tick([int ms = 10]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> until(
    bool Function() done, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final end = DateTime.now().add(timeout);
    while (!done() && DateTime.now().isBefore(end)) {
      await tick();
    }
  }

  List<String> started() => [for (final m in processor.uploads) m.lectureId];

  test(
    'the course\'s other ready lectures are sent for comparison, in order',
    () async {
      await lecture('r2', order: 2, status: 'ready');
      await lecture('r1', order: 1, status: 'ready');
      await lecture('busy', order: 3, status: 'processing');
      await lecture(
        'gone',
        order: 4,
        status: 'ready',
        deletedAt: DateTime.utc(2026),
      );
      await lecture('other', course: 'c2', status: 'ready');
      await lecture('new', order: 5);
      queue.start();
      await until(() => processor.uploads.isNotEmpty);

      expect(processor.uploads.single.compareLectureIds, ['r1', 'r2']);
    },
  );

  test('a PPTX waits for its PDF export, then is compared with it', () async {
    await lecture('pdf', fileName: 'Curs 3.pdf', order: 0);
    await lecture('pptx', fileName: 'curs 3.PPTX', order: 1);
    await lecture('other', fileName: 'Curs 4.pdf', order: 2);
    queue.start();
    await until(() => processor.uploads.length >= 2);
    await tick(100);
    expect(started(), [
      'pdf',
      'other',
    ], reason: 'same name, same course: one at a time');

    processor.finish('pdf');
    await tick(100);
    expect(started(), [
      'pdf',
      'other',
    ], reason: 'still waits while queued or processing');

    await (db.update(db.lectures)..where((l) => l.id.equals('pdf'))).write(
      const LecturesCompanion(status: Value('ready')),
    );
    queue.kick();
    await until(() => processor.uploads.length == 3);
    expect(started().last, 'pptx');
    expect(processor.uploads.last.compareLectureIds, contains('pdf'));
  });

  test('the same name in another course does not wait', () async {
    await lecture('a', fileName: 'Curs 1.pdf');
    await lecture('b', course: 'c2', fileName: 'Curs 1.pptx');
    queue.start();
    await until(() => processor.uploads.length == 2);
    expect(started(), unorderedEquals(['a', 'b']));
  });

  test(
    'a duplicate result removes the lecture and keeps its file on the original',
    () async {
      await lecture('orig', status: 'ready');
      await lecture('copy', order: 1);
      queue.start();
      await until(() => processor.uploads.isNotEmpty);
      processor.finish('copy', duplicateOf: 'orig');
      await until(() => queue.active.isEmpty);
      await tick(50);

      final copy = await (db.select(
        db.lectures,
      )..where((l) => l.id.equals('copy'))).getSingle();
      expect(copy.deletedAt, isNotNull);
      expect(copy.status, 'duplicate');
      final file = await (db.select(
        db.sourceFiles,
      )..where((f) => f.id.equals('sf-copy'))).getSingle();
      expect(file.lectureId, 'orig');
      expect(started(), [
        'copy',
      ], reason: 'a removed duplicate is not uploaded again');
    },
  );
}
