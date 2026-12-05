import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/storage/cloud_files.dart';
import 'package:study_app/core/storage/file_upload_settings.dart';
import 'package:study_app/core/storage/lecture_file_uploader.dart';

const user = '11111111-1111-4111-8111-111111111111';
const pdf = 'application/pdf';
const pptx =
    'application/vnd.openxmlformats-officedocument.presentationml.presentation';

/// An in-memory bucket.
class FakeCloud implements CloudFiles {
  final objects = <String, List<int>>{};
  final calls = <String>[];
  int failNextUploads = 0;
  bool failDownloads = false;

  @override
  Future<bool> exists(String path) async => objects.containsKey(path);

  @override
  Future<void> upload(String path, File file, String mimeType) async {
    calls.add('upload $path');
    if (failNextUploads > 0) {
      failNextUploads--;
      throw const SocketException('offline');
    }
    objects[path] = await file.readAsBytes();
  }

  @override
  Future<void> download(String path, File target) async {
    calls.add('download $path');
    if (failDownloads) throw const SocketException('offline');
    await target.parent.create(recursive: true);
    await target.writeAsBytes(objects[path]!);
  }

  @override
  Future<void> remove(List<String> paths) async {
    calls.add('remove ${paths.join(',')}');
    paths.forEach(objects.remove);
  }
}

void main() {
  late AppDatabase db;
  late Directory dir;
  late FakeCloud cloud;
  late FileUploadSettings settings;
  late LectureFileUploader uploader;
  String? signedIn;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    dir = Directory.systemTemp.createTempSync('uploader');
    cloud = FakeCloud();
    signedIn = user;
    settings = FileUploadSettings(directory: () async => dir);
    uploader = LectureFileUploader(
      db: db,
      cloud: () => cloud,
      userId: () => signedIn,
      settings: settings,
      downloads: () async =>
          Directory('${dir.path}${Platform.pathSeparator}downloads'),
      retryDelay: const Duration(milliseconds: 400),
    );
  });

  tearDown(() async {
    await uploader.dispose();
    await settings.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  /// A source file of lecture [lecture]; [onDisk] writes its local copy.
  Future<void> file(
    String id, {
    String hash = 'a',
    String mime = pdf,
    int size = 5,
    bool onDisk = true,
    bool local = true,
    String lecture = 'l1',
  }) async {
    final path = '${dir.path}${Platform.pathSeparator}$id.pdf';
    if (onDisk) File(path).writeAsStringSync('bytes of $id');
    await db
        .into(db.sourceFiles)
        .insert(
          SourceFilesCompanion.insert(
            id: id,
            courseId: 'c1',
            lectureId: Value(lecture),
            origin: 'folder',
            fileName: '$id.pdf',
            mimeType: mime,
            sizeBytes: size,
            sha256: hash * 64,
            localPath: Value(local ? path : null),
            fileModifiedAt: DateTime.utc(2026, 12, 1),
          ),
        );
  }

  Future<SourceFileRow> row(String id) =>
      (db.select(db.sourceFiles)..where((f) => f.id.equals(id))).getSingle();

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await uploader.idle;
    }
  }

  group('uploading', () {
    test(
      'a PDF is uploaded once per hash; every live row gets the path',
      () async {
        await file('sf1');
        await file('sf2', lecture: 'l2'); // same bytes, e.g. Moodle and Teams
        uploader.start();
        await settle();

        expect(cloud.calls, ['upload $user/${'a' * 64}']);
        for (final id in ['sf1', 'sf2']) {
          final r = await row(id);
          expect(r.storagePath, '$user/${'a' * 64}');
          expect(r.storedAt, isNotNull);
          expect(r.dirty, isTrue, reason: 'syncs to other devices');
        }
      },
    );

    test('already in the cloud: only the path is set', () async {
      cloud.objects['$user/${'a' * 64}'] = [1];
      await file('sf1');
      uploader.start();
      await settle();
      expect(cloud.calls, isEmpty);
      expect((await row('sf1')).storagePath, '$user/${'a' * 64}');
    });

    test('files found later are uploaded too', () async {
      uploader.start();
      await settle();
      await file('sf1', mime: pptx);
      await settle();
      expect(cloud.calls, ['upload $user/${'a' * 64}']);
    });

    test(
      'skipped: too large, not a document, no local copy, file missing',
      () async {
        await file('big', hash: 'b', size: LectureFileUploader.maxBytes + 1);
        await file('audio', hash: 'c', mime: 'audio/mpeg');
        await file('remote', hash: 'd', local: false, onDisk: false);
        await file('moved', hash: 'e', onDisk: false);
        uploader.start();
        await settle();
        expect(cloud.calls, isEmpty);
        expect(
          uploader.stateOf(await row('big')),
          CloudFileState.notUploadable,
        );
        expect(
          uploader.stateOf(await row('audio')),
          CloudFileState.notUploadable,
        );
        expect(
          uploader.stateOf(await row('remote')),
          CloudFileState.notOnThisDevice,
        );
      },
    );

    test('signed out: nothing until someone signs in', () async {
      signedIn = null;
      await file('sf1');
      uploader.start();
      await settle();
      expect(cloud.calls, isEmpty);
      signedIn = user;
      uploader.kick();
      await settle();
      expect(cloud.calls, hasLength(1));
    });

    test('switch off: stays on this device; switched on, it uploads', () async {
      await settings.save(enabled: false);
      await file('sf1');
      uploader.start();
      await settle();
      expect(cloud.calls, isEmpty);
      expect(
        uploader.stateOf(await row('sf1')),
        CloudFileState.onlyOnThisDevice,
      );

      await settings.save(enabled: true);
      await settle();
      expect(cloud.calls, hasLength(1));
      expect(uploader.stateOf(await row('sf1')), CloudFileState.inCloud);
    });

    test('a failed upload shows as failed and is retried by itself', () async {
      cloud.failNextUploads = 1;
      await file('sf1');
      uploader.start();
      await settle();
      expect(uploader.stateOf(await row('sf1')), CloudFileState.failed);
      expect((await row('sf1')).storagePath, isNull);

      await Future<void>.delayed(const Duration(milliseconds: 450));
      await settle();
      expect(cloud.calls, hasLength(2));
      expect(uploader.stateOf(await row('sf1')), CloudFileState.inCloud);
    });

    test('watchState follows the file into the cloud', () async {
      await file('sf1');
      final states = <CloudFileState>[];
      final sub = uploader.watchState('sf1').listen(states.add);
      addTearDown(sub.cancel);
      await settle();
      expect(states, [CloudFileState.waiting]);
      uploader.start();
      await settle();
      expect(states.last, CloudFileState.inCloud);
      expect(states, contains(CloudFileState.uploading));
    });
  });

  group('deleting', () {
    Future<void> delete(String id) async {
      await (db.update(db.sourceFiles)..where((f) => f.id.equals(id))).write(
        SourceFilesCompanion(deletedAt: Value(DateTime.utc(2026, 12, 5))),
      );
    }

    test('the cloud copy goes with the last live file that uses it', () async {
      await file('sf1');
      await file('sf2', lecture: 'l2');
      uploader.start();
      await settle();
      final path = '$user/${'a' * 64}';

      await delete('sf1');
      await settle();
      expect(cloud.objects, contains(path), reason: 'sf2 still uses it');

      await delete('sf2');
      await settle();
      expect(cloud.objects, isNot(contains(path)));
      expect(cloud.calls.where((c) => c.startsWith('remove')), hasLength(1));
      expect((await row('sf2')).storagePath, isNull);
    });
  });

  group('openLectureFile', () {
    test('a copy on this device is used as it is', () async {
      await file('sf1');
      expect(
        await uploader.openLectureFile('l1'),
        (await row('sf1')).localPath,
      );
      expect(cloud.calls, isEmpty);
    });

    test('otherwise the cloud copy is downloaded, once', () async {
      cloud.objects['$user/${'a' * 64}'] = 'hello'.codeUnits;
      await file('sf1', local: false, onDisk: false);
      await (db.update(db.sourceFiles)..where((f) => f.id.equals('sf1'))).write(
        SourceFilesCompanion(
          storagePath: Value('$user/${'a' * 64}'),
          storedAt: Value(DateTime.utc(2026, 12, 5)),
        ),
      );
      final path = await uploader.openLectureFile('l1');
      expect(File(path).readAsStringSync(), 'hello');
      expect(path, endsWith('${'a' * 64}.pdf'));

      await uploader.openLectureFile('l1');
      expect(
        cloud.calls.where((c) => c.startsWith('download')),
        hasLength(1),
        reason: 'the downloaded copy is reused',
      );
    });

    Future<FileOpenError?> errorFor(String lecture) async {
      try {
        await uploader.openLectureFile(lecture);
        return null;
      } on FileOpenException catch (e) {
        return e.error;
      }
    }

    test('errors the screen can show', () async {
      expect(await errorFor('nope'), FileOpenError.deleted);

      await file('remote', local: false, onDisk: false, lecture: 'l2');
      expect(await errorFor('l2'), FileOpenError.notInCloud);

      await (db.update(
        db.sourceFiles,
      )..where((f) => f.id.equals('remote'))).write(
        SourceFilesCompanion(
          storagePath: Value('$user/${'a' * 64}'),
          storedAt: Value(DateTime.utc(2026, 12, 5)),
        ),
      );
      cloud.failDownloads = true;
      expect(await errorFor('l2'), FileOpenError.offline);

      signedIn = null;
      expect(await errorFor('l2'), FileOpenError.signedOut);
    });
  });

  group('FileUploadSettings', () {
    test('on by default, saved per device, unreadable means on', () async {
      expect(await settings.load(), isTrue);
      await settings.save(enabled: false);
      final again = FileUploadSettings(directory: () async => dir);
      addTearDown(again.dispose);
      expect(await again.load(), isFalse);

      File('${dir.path}${Platform.pathSeparator}file_upload.json')
          .writeAsStringSync('{oops');
      final broken = FileUploadSettings(directory: () async => dir);
      addTearDown(broken.dispose);
      expect(await broken.load(), isTrue);
    });
  });
}
