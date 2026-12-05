import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/drift_lecture_sink.dart';
import 'package:study_app/core/watcher/lecture_retry.dart';
import 'package:study_app/core/watcher/processing_selection.dart';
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
    String? storagePath,
    DateTime? updatedAt,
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
            storagePath: Value(storagePath),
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
            updatedAt: updatedAt == null
                ? const Value.absent()
                : Value(updatedAt),
          ),
        );
  }

  Future<LectureRow> row(String id) =>
      (db.select(db.lectures)..where((l) => l.id.equals(id))).getSingle();

  Future<void> tick([int ms = 60]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  /// Waits until [done] holds (or [timeout] passes), so a slow machine running the whole suite
  /// does not fail a fixed wait (#273). The expectations after it still check the result.
  Future<void> until(
    bool Function() done, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final end = DateTime.now().add(timeout);
    while (!done() && DateTime.now().isBefore(end)) {
      await tick(10);
    }
  }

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

  group('a lecture with no file here is processed from the cloud (#188)', () {
    final now = DateTime.utc(2026, 12, 5, 12);
    final old = now.subtract(const Duration(minutes: 11));
    final downloads = <String>[];
    Object? downloadError;

    setUp(() async {
      await queue.dispose();
      downloads.clear();
      downloadError = null;
      queue = LectureUploadQueue(
        db: db,
        processor: (sink) => processor = FakeProcessor(sink),
        sink: DriftLectureSink(db),
        canUpload: () => signedIn,
        cloudCopy: (lectureId) async {
          downloads.add(lectureId);
          final error = downloadError;
          if (error != null) throw error;
          // Named like openLectureFile names a download: {sha256}{extension}.
          return '${dir.path}${Platform.pathSeparator}$lectureId.pdf';
        },
        retryInterval: const Duration(milliseconds: 150),
        clock: () => now,
      );
    });

    test('the cloud copy is downloaded and uploaded', () async {
      await lecture(
        'l1',
        localPath: false,
        storagePath: 'u/l1',
        updatedAt: old,
      );
      queue.start();
      await tick();
      expect(downloads, ['l1']);
      expect(processor.uploads.single.lectureId, 'l1');
      expect(processor.filePaths.single, endsWith('l1.pdf'));
    });

    test(
      'a lecture changed in the last 10 minutes waits for its own device',
      () async {
        await lecture(
          'l1',
          localPath: false,
          storagePath: 'u/l1',
          updatedAt: now.subtract(const Duration(minutes: 2)),
        );
        queue.start();
        await tick();
        expect(downloads, isEmpty);
        expect(processor.uploads, isEmpty);
      },
    );

    test('not in the cloud: skipped, nothing downloaded', () async {
      await lecture('l1', localPath: false, updatedAt: old);
      queue.start();
      await tick();
      expect(downloads, isEmpty);
      expect(processor.uploads, isEmpty);
    });

    test('a failed download leaves it pending and is retried', () async {
      downloadError = Exception('offline');
      await lecture(
        'l1',
        localPath: false,
        storagePath: 'u/l1',
        updatedAt: old,
      );
      queue.start();
      await tick();
      expect(downloads, ['l1']);
      expect(processor.uploads, isEmpty);
      expect((await row('l1')).status, 'pending');

      downloadError = null;
      await tick(250); // retry tick
      expect(downloads, ['l1', 'l1']);
      expect(processor.uploads.single.lectureId, 'l1');
    });

    test('a local copy of another source file wins over the cloud and becomes the source', () async {
      await lecture(
        'l1',
        localPath: false,
        storagePath: 'u/l1',
        updatedAt: old,
      );
      final other = '${dir.path}${Platform.pathSeparator}teams.pdf';
      File(other).writeAsStringSync('x');
      await db
          .into(db.sourceFiles)
          .insert(
            SourceFilesCompanion.insert(
              id: 'sf-teams',
              courseId: 'c1',
              lectureId: const Value('l1'),
              origin: 'folder',
              fileName: 'teams.pdf',
              mimeType: 'application/pdf',
              sizeBytes: 1,
              sha256: 'l1',
              localPath: Value(other),
              fileModifiedAt: DateTime.utc(2026),
            ),
          );
      queue.start();
      await tick();
      expect(downloads, isEmpty);
      expect(processor.filePaths.single, other);
      final updated = await row('l1');
      expect(updated.sourceFileId, 'sf-teams');
      expect(updated.dirty, isTrue);
    });

    test('the upload is named after the file that was downloaded', () async {
      await lecture(
        'l1',
        localPath: false,
        storagePath: 'u/l1',
        updatedAt: old,
      );
      await db
          .into(db.sourceFiles)
          .insert(
            SourceFilesCompanion.insert(
              id: 'sf-slides',
              courseId: 'c1',
              lectureId: const Value('l1'),
              origin: 'moodle',
              fileName: 'Curs 1.pptx',
              mimeType:
                  'application/vnd.openxmlformats-officedocument.'
                  'presentationml.presentation',
              sizeBytes: 1,
              sha256: 'slides',
              storagePath: const Value('u/slides'),
              fileModifiedAt: DateTime.utc(2026),
            ),
          );
      await queue.dispose();
      queue = LectureUploadQueue(
        db: db,
        processor: (sink) => processor = FakeProcessor(sink),
        sink: DriftLectureSink(db),
        canUpload: () => signedIn,
        cloudCopy: (_) async =>
            '${dir.path}${Platform.pathSeparator}slides.pptx',
        clock: () => now,
      );
      queue.start();
      await tick();
      expect(processor.filePaths.single, endsWith('slides.pptx'));
      final updated = await row('l1');
      expect(updated.sourceFileId, 'sf-slides');
    });

    test('a deleted source file is never used', () async {
      await lecture(
        'l1',
        localPath: false,
        storagePath: 'u/l1',
        updatedAt: old,
      );
      await (db.update(db.sourceFiles)..where((f) => f.id.equals('sf-l1')))
          .write(SourceFilesCompanion(deletedAt: Value(now)));
      queue.start();
      await tick();
      expect(downloads, isEmpty);
      expect(processor.uploads, isEmpty);
    });
  });

  group('Moodle courses wait until chosen (#90)', () {
    late ProcessingSelection selection;
    setUp(() async {
      selection = ProcessingSelection(directory: () async => dir);
      await queue.dispose();
      queue = LectureUploadQueue(
        db: db,
        processor: (sink) => processor = FakeProcessor(sink),
        sink: DriftLectureSink(db),
        canUpload: () => signedIn,
        selection: selection,
        retryInterval: const Duration(milliseconds: 150),
      );
      Future<void> course(String id, String source) => db
          .into(db.courses)
          .insert(CoursesCompanion.insert(id: id, name: id, source: source));
      await course('c1', 'moodle');
    });
    tearDown(() => selection.dispose());

    test('a Moodle course that was not chosen is not uploaded', () async {
      await lecture('l1');
      queue.start();
      await tick();
      expect(processor.uploads, isEmpty);
      expect((await row('l1')).status, 'pending');
    });

    test('choosing the course starts its uploads at once', () async {
      await lecture('l1');
      queue.start();
      await tick();
      await selection.setChosen('c1', chosen: true);
      await tick();
      expect(processor.uploads.single.lectureId, 'l1');
    });

    test('watched-folder courses are always processed', () async {
      await (db.update(db.courses)..where((c) => c.id.equals('c1'))).write(
        const CoursesCompanion(source: Value('folder')),
      );
      await lecture('l1');
      queue.start();
      await tick();
      expect(processor.uploads.single.lectureId, 'l1');
    });
  });

  group('ProcessingSelection', () {
    test('choices are saved, survive a restart and are announced', () async {
      final a = ProcessingSelection(directory: () async => dir);
      addTearDown(a.dispose);
      final events = <Set<String>>[];
      final sub = a.watch().listen(events.add);
      await tick(20);
      await a.setChosen('c1', chosen: true);
      await a.setChosen('c2', chosen: true);
      await a.setChosen('c1', chosen: false);
      await a.setChosen('c1', chosen: false); // no change, no event
      await tick(20);
      await sub.cancel();
      expect(events, [
        <String>{},
        {'c1'},
        {'c1', 'c2'},
        {'c2'},
      ]);

      final b = ProcessingSelection(directory: () async => dir);
      addTearDown(b.dispose);
      expect(await b.load(), {'c2'});
      expect(await b.isChosen('c2'), isTrue);
    });

    test('nothing saved on this device: the inferred courses, not cached; '
        'the first choice starts from them (#266)', () async {
      var inUse = {'c1'};
      final s = ProcessingSelection(
        directory: () async => dir,
        inferred: () async => inUse,
      );
      addTearDown(s.dispose);
      expect(await s.load(), {'c1'});
      inUse = {'c1', 'c2'}; // e.g. another device processed c2's lectures
      expect(await s.isChosen('c2'), isTrue);

      await s.setChosen('c3', chosen: true);
      expect(await s.load(), {'c1', 'c2', 'c3'});
      inUse = {};
      expect(await s.load(), {'c1', 'c2', 'c3'}, reason: 'saved now');

      final again = ProcessingSelection(
        directory: () async => dir,
        inferred: () async => {'c9'},
      );
      addTearDown(again.dispose);
      expect(await again.load(), {'c1', 'c2', 'c3'});
    });

    test(
      'a saved empty choice is not overridden by the inferred one',
      () async {
        final a = ProcessingSelection(directory: () async => dir);
        addTearDown(a.dispose);
        await a.setChosen('c1', chosen: true);
        await a.setChosen('c1', chosen: false);
        final b = ProcessingSelection(
          directory: () async => dir,
          inferred: () async => {'c1'},
        );
        addTearDown(b.dispose);
        expect(await b.load(), isEmpty);
      },
    );

    test('inferring fails: nothing chosen, no crash', () async {
      final s = ProcessingSelection(
        directory: () async => dir,
        inferred: () async => throw StateError('db closed'),
      );
      addTearDown(s.dispose);
      expect(await s.load(), isEmpty);
    });

    test(
      'coursesInUse: Moodle courses with a processed lecture or a plan',
      () async {
        Future<void> course(
          String id, {
          String source = 'moodle',
          bool deleted = false,
        }) => db
            .into(db.courses)
            .insert(
              CoursesCompanion.insert(
                id: id,
                name: id,
                source: source,
                deletedAt: Value(deleted ? DateTime.utc(2026) : null),
              ),
            );
        Future<void> lectureIn(
          String id,
          String courseId,
          String status,
        ) async {
          await db
              .into(db.sourceFiles)
              .insert(
                SourceFilesCompanion.insert(
                  id: 'sf-$id',
                  courseId: courseId,
                  origin: 'moodle',
                  fileName: '$id.pdf',
                  mimeType: 'application/pdf',
                  sizeBytes: 1,
                  sha256: id,
                  fileModifiedAt: DateTime.utc(2026),
                ),
              );
          await db
              .into(db.lectures)
              .insert(
                LecturesCompanion.insert(
                  id: id,
                  courseId: courseId,
                  sourceFileId: 'sf-$id',
                  title: id,
                  outputLanguage: 'en',
                  status: Value(status),
                ),
              );
        }

        await course('processed');
        await lectureIn('p1', 'processed', 'pending');
        await lectureIn('p2', 'processed', 'ready');
        await course('failed');
        await lectureIn('f1', 'failed', 'failed');
        await course('waiting');
        await lectureIn('w1', 'waiting', 'pending');
        await course('planned');
        await lectureIn('x1', 'planned', 'pending');
        await db
            .into(db.studyPlans)
            .insert(
              StudyPlansCompanion.insert(
                id: 'plan',
                courseId: 'planned',
                hoursPerDay: '{}',
                startDate: '2026-12-01',
                fits: true,
                requiredHoursPerDay: 1,
                generatedAt: DateTime.utc(2026),
              ),
            );
        await course('folder', source: 'folder');
        await lectureIn('d1', 'folder', 'ready');
        await course('gone', deleted: true);
        await lectureIn('g1', 'gone', 'ready');

        expect(await coursesInUse(db), {'processed', 'failed', 'planned'});
      },
    );

    test('a corrupt file means nothing chosen', () async {
      File('${dir.path}${Platform.pathSeparator}processing_courses.json')
          .writeAsStringSync('nope');
      final s = ProcessingSelection(directory: () async => dir);
      addTearDown(s.dispose);
      expect(await s.load(), isEmpty);
    });
  });

  group('Study-plan order and quota pause (#117)', () {
    var now = DateTime.utc(2026, 12, 5, 10);

    setUp(() async {
      now = DateTime.utc(2026, 12, 5, 10);
      await queue.dispose();
      queue = LectureUploadQueue(
        db: db,
        processor: (sink) => processor = FakeProcessor(sink),
        sink: DriftLectureSink(db),
        canUpload: () => signedIn,
        concurrency: 1,
        retryInterval: const Duration(milliseconds: 150),
        shortQuotaPause: const Duration(minutes: 10),
        dailyQuotaReset: (at) => at.add(const Duration(hours: 22)),
        clock: () => now,
      );
    });

    Future<void> plan(
      String id, {
      bool deleted = false,
      required Map<String, String> tasks,
      Set<String> done = const {},
    }) async {
      await db
          .into(db.studyPlans)
          .insert(
            StudyPlansCompanion.insert(
              id: id,
              courseId: 'c1',
              hoursPerDay: '{}',
              startDate: '2026-12-05',
              fits: true,
              requiredHoursPerDay: 1,
              generatedAt: DateTime.utc(2026),
              deletedAt: Value(deleted ? DateTime.utc(2026) : null),
            ),
          );
      for (final MapEntry(key: lectureId, value: date) in tasks.entries) {
        await db
            .into(db.studyTasks)
            .insert(
              StudyTasksCompanion.insert(
                id: '$id-$lectureId',
                planId: id,
                date: date,
                phase: 'learn',
                type: 'learn_lecture',
                lectureId: Value(lectureId),
                estimatedMinutes: 30,
                doneAt: Value(
                  done.contains(lectureId) ? DateTime.utc(2026) : null,
                ),
              ),
            );
      }
    }

    Future<List<String>> uploadAll(int count) async {
      queue.start();
      for (var i = 0; i < count; i++) {
        await tick();
        processor.finish(processor.uploads.last.lectureId);
      }
      await tick();
      return processor.uploads.map((m) => m.lectureId).toList();
    }

    test(
      'planned lectures go first, by task date; the rest in lecture order',
      () async {
        for (final (i, id) in ['a', 'b', 'c', 'd', 'e', 'f'].indexed) {
          await lecture(id, order: i);
        }
        await plan(
          'p1',
          tasks: {'e': '2026-12-06', 'c': '2026-12-08', 'a': '2026-12-01'},
          done: {'a'},
        );
        await plan('old', deleted: true, tasks: {'f': '2026-12-01'});
        expect(await uploadAll(6), ['e', 'c', 'a', 'b', 'd', 'f']);
      },
    );

    test(
      'an opened lecture jumps the queue but waits for a free slot',
      () async {
        await lecture('a');
        await lecture('b', order: 1);
        await lecture('c', order: 2);
        await plan('p1', tasks: {'b': '2026-12-06'});
        queue.start();
        await tick();
        expect(processor.uploads.single.lectureId, 'b');

        queue.prioritize('c');
        await tick();
        expect(processor.uploads, hasLength(1), reason: 'no slot free yet');
        processor.finish('b');
        await tick();
        processor.finish('c');
        await tick();
        processor.finish('a');
        await tick();
        expect(processor.uploads.map((m) => m.lectureId), ['b', 'c', 'a']);
      },
    );

    test(
      'a daily quota error pauses the queue and keeps the lecture pending',
      () async {
        await lecture('a', status: 'queued', jobId: 'j1');
        await lecture('b', order: 1);
        processor.failWith = const WorkerException(
          'generation_failed',
          'Gemini free-tier daily quota for gemini-2.5-flash is used up; '
              'try tomorrow or use another model.',
        );
        queue.start();
        await tick();
        expect(processor.resumed, ['a']);
        final a = await row('a');
        expect(a.status, 'pending');
        expect(a.errorCode, isNull);
        expect(
          queue.pause.value,
          QueuePause(
            until: now.add(const Duration(hours: 22)),
            reason: QuotaError.daily,
          ),
        );
        await tick(250);
        expect(processor.uploads, isEmpty, reason: 'paused');

        processor.failWith = null;
        now = now.add(const Duration(hours: 23));
        await tick(250); // retry tick
        expect(queue.pause.value, isNull);
        expect(processor.uploads.map((m) => m.lectureId), ['a']);
      },
    );

    test('a per-minute limit pauses for a short while', () async {
      await lecture('a');
      queue.start();
      await tick();
      processor.failWith = const WorkerException(
        'generation_failed',
        'Gemini free-tier quota reached; try later.',
      );
      processor.finish('a');
      await tick();
      expect((await row('a')).status, 'pending');
      expect(
        queue.pause.value,
        QueuePause(
          until: now.add(const Duration(minutes: 10)),
          reason: QuotaError.shortTerm,
        ),
      );
    });

    test('other generation failures still mark the lecture failed', () async {
      await lecture('a');
      queue.start();
      await tick();
      processor.failWith = const WorkerException(
        'generation_failed',
        'No flashcards or questions passed the checks.',
      );
      processor.finish('a');
      await tick();
      expect((await row('a')).status, 'failed');
      expect(queue.pause.value, isNull);
    });
  });

  group('quota_exceeded from the worker (#154, contract v5)', () {
    var now = DateTime.utc(2026, 12, 5, 10);

    setUp(() async {
      now = DateTime.utc(2026, 12, 5, 10);
      await queue.dispose();
      queue = LectureUploadQueue(
        db: db,
        processor: (sink) => processor = FakeProcessor(sink),
        sink: DriftLectureSink(db),
        canUpload: () => signedIn,
        retryInterval: const Duration(milliseconds: 150),
        dailyQuotaReset: (at) => at.add(const Duration(hours: 22)),
        clock: () => now,
      );
    });

    Future<QueuePause?> failWith(WorkerException error) async {
      await lecture('a', status: 'queued', jobId: 'j1');
      processor.failWith = error;
      queue.start();
      await tick();
      expect((await row('a')).status, 'pending', reason: 'not failed');
      expect((await row('a')).errorCode, isNull);
      return queue.pause.value;
    }

    test('pauses until retry_at; far away is the daily limit', () async {
      final pause = await failWith(
        WorkerException(
          'quota_exceeded',
          'The AI daily limit is used up.',
          retryAt: DateTime.utc(2026, 12, 6, 8),
        ),
      );
      expect(pause?.until.toUtc(), DateTime.utc(2026, 12, 6, 8));
      expect(pause?.reason, QuotaError.daily);
    });

    test('a close retry_at is a short pause, until exactly then', () async {
      final pause = await failWith(
        WorkerException(
          'quota_exceeded',
          'Rate limited.',
          retryAt: DateTime.utc(2026, 12, 5, 10, 1),
        ),
      );
      expect(pause?.until.toUtc(), DateTime.utc(2026, 12, 5, 10, 1));
      expect(pause?.reason, QuotaError.shortTerm);
    });

    test('without retry_at (or one in the past) the queue estimates', () async {
      final pause = await failWith(
        WorkerException(
          'quota_exceeded',
          'Daily quota used up.',
          retryAt: DateTime.utc(2026, 12, 5, 9),
        ),
      );
      expect(pause?.until.toUtc(), now.add(const Duration(hours: 22)));
      expect(pause?.reason, QuotaError.daily);
    });

    test(
      'lectures stored as failed with quota_exceeded go back to the queue',
      () async {
        await lecture('a', status: 'failed');
        await (db.update(db.lectures)..where((l) => l.id.equals('a'))).write(
          const LecturesCompanion(errorCode: Value('quota_exceeded')),
        );
        await lecture('b', order: 1, status: 'failed');
        await (db.update(db.lectures)..where((l) => l.id.equals('b'))).write(
          const LecturesCompanion(errorCode: Value('extraction_failed')),
        );
        queue.start();
        await tick();
        final a = await row('a');
        expect(a.status, isNot('failed'));
        expect(a.errorCode, isNull);
        expect(a.dirty, isTrue);
        expect(processor.uploads.map((m) => m.lectureId), ['a']);
        expect(
          (await row('b')).status,
          'failed',
          reason: 'a real failure stays',
        );

        // Arriving later (e.g. pulled by sync) works too.
        await lecture('c', order: 2, status: 'failed');
        await (db.update(db.lectures)..where((l) => l.id.equals('c'))).write(
          const LecturesCompanion(errorCode: Value('quota_exceeded')),
        );
        await tick();
        expect((await row('c')).status, isNot('failed'));
      },
    );
  });

  group('the pause is saved and shown (#126)', () {
    var now = DateTime.utc(2026, 12, 5, 10);
    final quota = const WorkerException(
      'generation_failed',
      'Gemini free-tier daily quota for gemini-2.5-flash is used up; try tomorrow.',
    );

    LectureUploadQueue saving() => LectureUploadQueue(
      db: db,
      processor: (sink) => processor = FakeProcessor(sink),
      sink: DriftLectureSink(db),
      canUpload: () => signedIn,
      retryInterval: const Duration(milliseconds: 150),
      dailyQuotaReset: (at) => at.add(const Duration(hours: 5)),
      pauseDirectory: () async => dir,
      clock: () => now,
    );

    File pauseFile() =>
        File('${dir.path}${Platform.pathSeparator}processing_pause.json');

    setUp(() async {
      now = DateTime.utc(2026, 12, 5, 10);
      await queue.dispose();
      queue = saving();
    });

    test(
      'a restart keeps the pause and uploads nothing until it ends',
      () async {
        await lecture('a', status: 'queued', jobId: 'j1');
        await lecture('b', order: 1);
        processor.failWith = quota;
        queue.start();
        await until(() => pauseFile().existsSync());
        expect(pauseFile().existsSync(), isTrue);
        await queue.dispose();

        processor.failWith = null;
        queue = saving()..start();
        await until(() => queue.pause.value != null);
        await tick();
        expect(
          processor.uploads,
          isEmpty,
          reason: 'still paused after restart',
        );
        expect(queue.pause.value?.reason, QuotaError.daily);
        expect(
          queue.pause.value?.until,
          DateTime.utc(2026, 12, 5, 15).toLocal(),
        );

        now = now.add(const Duration(hours: 6));
        await until(
          () =>
              queue.pause.value == null &&
              processor.uploads.length >= 2 &&
              !pauseFile().existsSync(),
        );
        expect(queue.pause.value, isNull);
        expect(processor.uploads.map((m) => m.lectureId), ['a', 'b']);
        expect(
          pauseFile().existsSync(),
          isFalse,
          reason: 'cleared when it ends',
        );
      },
    );

    test(
      'a saved pause that already ended, or a corrupt file, is ignored',
      () async {
        pauseFile().writeAsStringSync(
          jsonEncode(
            QueuePause(
              until: now.subtract(const Duration(minutes: 1)),
              reason: QuotaError.daily,
            ).toJson(),
          ),
        );
        await lecture('a');
        queue.start();
        await until(() => processor.uploads.isNotEmpty);
        expect(queue.pause.value, isNull);
        expect(processor.uploads.single.lectureId, 'a');

        await queue.dispose();
        pauseFile().writeAsStringSync('nope');
        queue = saving()..start();
        await tick();
        expect(queue.pause.value, isNull);
      },
    );

    test('watchPause reports the current pause and its changes', () async {
      await lecture('a');
      queue.start();
      final seen = <QueuePause?>[];
      final sub = queue.watchPause().listen(seen.add);
      addTearDown(sub.cancel);
      await until(() => processor.uploads.isNotEmpty);
      processor.failWith = quota;
      processor.finish('a');
      await until(() => seen.length >= 2);
      now = now.add(const Duration(hours: 6));
      await until(() => seen.length >= 3);
      expect(seen, [
        null,
        QueuePause(
          until: DateTime.utc(2026, 12, 5, 15),
          reason: QuotaError.daily,
        ),
        null,
      ]);
    });

    test('QueuePause JSON round trip', () {
      final pause = QueuePause(
        until: DateTime.utc(2026, 12, 6, 8),
        reason: QuotaError.shortTerm,
      );
      expect(QueuePause.fromJson(pause.toJson()), pause);
      expect(QueuePause.fromJson({'until': 'x', 'reason': 'daily'}), isNull);
      expect(
        QueuePause.fromJson({'until': '2026-12-06', 'reason': 'x'}),
        isNull,
      );
      expect(QueuePause.fromJson(null), isNull);
    });
  });

  group('quota helpers (#117)', () {
    test('quota_exceeded: retry_at decides daily or short', () {
      final now = DateTime.utc(2026, 12, 5, 10);
      QuotaError? of(DateTime? retryAt, [String message = 'limit']) =>
          QuotaError.of(
            WorkerException('quota_exceeded', message, retryAt: retryAt),
            now: now,
          );
      expect(of(DateTime.utc(2026, 12, 6, 8)), QuotaError.daily);
      expect(of(DateTime.utc(2026, 12, 5, 10, 2)), QuotaError.shortTerm);
      expect(of(null), QuotaError.shortTerm);
      expect(of(null, 'daily limit'), QuotaError.daily);
      expect(of(DateTime.utc(2026, 12, 5, 9), 'daily limit'), QuotaError.daily);
    });

    test('QuotaError tells quota messages apart', () {
      QuotaError? of(String code, String message) =>
          QuotaError.of(WorkerException(code, message));
      expect(
        of('generation_failed', 'Daily quota for x is used up; try tomorrow'),
        QuotaError.daily,
      );
      expect(
        of('generation_failed', 'Gemini free-tier quota reached; try later.'),
        QuotaError.shortTerm,
      );
      expect(
        of('generation_failed', 'Claude is rate limited; try again later.'),
        QuotaError.shortTerm,
      );
      expect(of('generation_failed', 'Output did not validate'), isNull);
      expect(of('extraction_failed', 'quota'), isNull);
    });

    test('the Gemini daily quota is back at the next 08:00 UTC', () {
      expect(
        nextGeminiQuotaReset(DateTime.utc(2026, 12, 5, 7, 59)),
        DateTime.utc(2026, 12, 5, 8),
      );
      expect(
        nextGeminiQuotaReset(DateTime.utc(2026, 12, 5, 8)),
        DateTime.utc(2026, 12, 6, 8),
      );
      expect(
        nextGeminiQuotaReset(DateTime.utc(2026, 12, 31, 23)),
        DateTime.utc(2027, 1, 1, 8),
      );
    });
  });

  group('LectureRetry (#100)', () {
    test('a retried lecture goes back to pending, marked for sync, and is uploaded', () async {
      await lecture('l1', status: 'failed', jobId: 'old-job');
      await (db.update(db.lectures)..where((l) => l.id.equals('l1'))).write(
        const LecturesCompanion(
          errorCode: Value('generation_failed'),
          dirty: Value(false),
        ),
      );
      queue.start();
      await tick();
      expect(
        processor.uploads,
        isEmpty,
        reason: 'failed lectures are not retried by themselves',
      );

      final at = DateTime.utc(2026, 12, 6, 9);
      expect(
        await LectureRetry(db, clock: () => at).retryLecture('l1'),
        isTrue,
      );
      final retried = await row('l1');
      expect(retried.status, isNot('failed'));
      expect(retried.errorCode, isNull);
      expect(retried.updatedAt.toUtc(), at);
      await tick();
      expect(processor.uploads.single.lectureId, 'l1');
    });

    test('only failed, live lectures are retried', () async {
      await lecture('l1', status: 'failed');
      await lecture('l2', order: 1, status: 'ready');
      await lecture('l3', order: 2, status: 'failed');
      await lecture('l4', order: 3, status: 'failed');
      await (db.update(db.lectures)..where((l) => l.id.equals('l4'))).write(
        LecturesCompanion(deletedAt: Value(DateTime.utc(2026))),
      );
      final retry = LectureRetry(db);
      expect(await retry.retryLecture('l2'), isFalse);
      expect(await retry.retryLecture('missing'), isFalse);
      expect(await retry.retryFailed('c1'), 2);
      expect((await row('l1')).status, 'pending');
      expect((await row('l2')).status, 'ready');
      expect((await row('l3')).status, 'pending');
      expect((await row('l4')).status, 'failed');
      expect(await retry.retryFailed('c1'), 0, reason: 'nothing left to retry');
    });
  });
}
