import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/local_data_cleaner.dart';
import 'package:study_app/core/moodle/moodle_account.dart';
import 'package:study_app/core/sync/remote_store.dart';
import 'package:study_app/core/sync/sync_controller.dart';
import 'package:study_app/core/sync/sync_service.dart';

/// A sync round that finishes when the test says so.
class SlowSync extends SyncService {
  SlowSync(AppDatabase db) : super(db, _NoRemote());

  final rounds = <Completer<void>>[];

  @override
  Future<SyncResult> syncOnce() async {
    final c = Completer<void>();
    rounds.add(c);
    await c.future;
    return const SyncResult(pulled: 0, pushed: 0, failed: 0);
  }
}

class _NoRemote implements RemoteStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late AppDatabase db;
  late Directory downloads;
  late InMemoryMoodleTokenStore moodleStore;
  late MoodleAccountService moodle;
  late LocalDataCleaner cleaner;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    downloads = Directory.systemTemp.createTempSync('moodle_files');
    File('${downloads.path}/c1/1_L1.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('pdf');
    moodleStore = InMemoryMoodleTokenStore()
      ..value = '{"site_url":"https://m.example.edu","token":"t","user_id":4}';
    moodle = MoodleAccountService(store: moodleStore);
    cleaner = LocalDataCleaner(
      db,
      moodle: moodle,
      moodleDownloads: () async => downloads,
    );

    await db
        .into(db.courses)
        .insert(
          CoursesCompanion.insert(
            id: 'c1',
            name: 'Algo',
            source: 'folder',
            dirty: const Value(true),
          ),
        );
    await db
        .into(db.lectures)
        .insert(
          LecturesCompanion.insert(
            id: 'l1',
            courseId: 'c1',
            sourceFileId: 's1',
            title: 'L1',
            outputLanguage: 'en',
            dirty: const Value(true),
          ),
        );
    await db
        .into(db.flashcards)
        .insert(
          FlashcardsCompanion.insert(
            id: 'f1',
            lectureId: 'l1',
            courseId: 'c1',
            front: 'Q',
            back: 'A',
            bloomLevel: 'remember',
          ),
        );
    await db
        .into(db.cardStates)
        .insert(
          CardStatesCompanion.insert(
            cardId: 'f1',
            state: 'review',
            due: DateTime.utc(2026),
          ),
        );
  });

  tearDown(() async {
    await moodle.dispose();
    await db.close();
    if (downloads.existsSync()) downloads.deleteSync(recursive: true);
  });

  test('counts local changes not synced yet', () async {
    expect(await cleaner.unsyncedChanges(), 2); // the course and the lecture
  });

  test(
    'clear empties every table, signs out of Moodle and deletes its files',
    () async {
      await cleaner.clear();
      for (final table in db.allTables) {
        expect(
          await db.select(table).get(),
          isEmpty,
          reason: table.actualTableName,
        );
      }
      expect(await moodle.account(), isNull);
      expect(moodleStore.value, isNull);
      expect(downloads.existsSync(), isFalse);
      expect(await cleaner.unsyncedChanges(), 0);
    },
  );

  test('lecture files downloaded from the cloud are deleted (#188)', () async {
    final lectureFiles = Directory.systemTemp.createTempSync('lecture_files');
    addTearDown(() {
      if (lectureFiles.existsSync()) lectureFiles.deleteSync(recursive: true);
    });
    File('${lectureFiles.path}/${'a' * 64}.pdf').writeAsStringSync('pdf');
    await LocalDataCleaner(
      db,
      lectureFileDownloads: () async => lectureFiles,
    ).clear();
    expect(lectureFiles.existsSync(), isFalse);
  });

  test('works without Moodle or downloads, and twice in a row', () async {
    final plain = LocalDataCleaner(db);
    await plain.clear();
    await plain.clear();
    expect(await db.select(db.courses).get(), isEmpty);
  });

  test(
    'the app keeps working after a clear (new data can be written)',
    () async {
      await cleaner.clear();
      await db
          .into(db.courses)
          .insert(
            CoursesCompanion.insert(
              id: 'c2',
              name: 'Next user',
              source: 'manual',
            ),
          );
      expect((await db.select(db.courses).getSingle()).name, 'Next user');
    },
  );

  test('clear waits for a running sync round', () async {
    final sync = SlowSync(db);
    final controller = SyncController(sync, canSync: () => true);
    addTearDown(controller.dispose);
    final waiting = LocalDataCleaner(db, waitForSync: controller.idle);

    unawaited(controller.syncNow());
    await Future<void>.delayed(Duration.zero);
    expect(sync.rounds, hasLength(1));

    var cleared = false;
    final clearing = waiting.clear().then((_) => cleared = true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(cleared, isFalse, reason: 'the round is still running');
    expect(await db.select(db.courses).get(), hasLength(1));

    sync.rounds.single.complete();
    await clearing;
    expect(await db.select(db.courses).get(), isEmpty);
  });

  test('idle waits for every overlapping round', () async {
    final sync = SlowSync(db);
    final controller = SyncController(sync, canSync: () => true);
    addTearDown(controller.dispose);
    unawaited(controller.syncNow());
    unawaited(controller.syncNow());
    await Future<void>.delayed(Duration.zero);
    var idle = false;
    final waiting = controller.idle().then((_) => idle = true);
    sync.rounds.last.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(idle, isFalse, reason: 'the first round is still running');
    sync.rounds.first.complete();
    await waiting;
  });

  test('idle completes at once when no round is running', () async {
    final controller = SyncController(SlowSync(db), canSync: () => true);
    addTearDown(controller.dispose);
    await controller.idle().timeout(const Duration(seconds: 1));
  });
}
