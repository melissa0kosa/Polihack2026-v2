import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/course_sources.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/repositories/drift_notes_repository.dart';
import 'package:study_app/core/db/study_preferences_repository.dart';
import 'package:study_app/core/sync/remote_store.dart';
import 'package:study_app/core/sync/sync_controller.dart';
import 'package:study_app/core/sync/sync_service.dart';

/// In-memory server: assigns `server_updated_at` on every write, like the Supabase trigger.
class FakeRemote implements RemoteStore {
  final tables = <String, Map<String, Map<String, Object?>>>{};
  final upserts = <String, List<List<Map<String, Object?>>>>{};
  var _tick = 0;
  bool offline = false;
  Set<String> rejectIds = {};

  /// Tables this server lacks (migration not applied): every request on them fails.
  Set<String> missingTables = {};
  void Function(String table)? onUpsert;

  /// Tables with one live row per user, like Supabase's `study_preferences_one_per_user`.
  Set<String> oneLivePerUser = {};

  String _stamp() => DateTime.utc(
    2026,
    12,
    5,
  ).add(Duration(seconds: ++_tick)).toIso8601String();

  /// A row written on the server (by the worker or another device).
  void put(String table, Map<String, Object?> row, {String key = 'id'}) {
    tables.putIfAbsent(table, () => {})[row[key]! as String] = {
      'user_id': 'u1',
      'created_at': '2026-12-01T00:00:00.000Z',
      'deleted_at': null,
      ...row,
      'server_updated_at': _stamp(),
    };
  }

  @override
  Future<List<Map<String, Object?>>> fetchChanged(
    String table, {
    DateTime? since,
    required int limit,
  }) async {
    if (offline) throw Exception('offline');
    if (missingTables.contains(table)) {
      throw Exception('relation does not exist');
    }
    final rows =
        (tables[table]?.values ?? const <Map<String, Object?>>[])
            .where(
              (r) =>
                  since == null ||
                  DateTime.parse(r['server_updated_at']! as String)
                      .isAfter(since),
            )
            .toList()
          ..sort(
            (a, b) => (a['server_updated_at']! as String).compareTo(
              b['server_updated_at']! as String,
            ),
          );
    return rows.take(limit).map((r) => {...r}).toList();
  }

  @override
  Future<void> upsert(
    String table,
    List<Map<String, Object?>> rows, {
    required String onConflict,
  }) async {
    if (offline) throw Exception('offline');
    if (missingTables.contains(table)) {
      throw Exception('relation does not exist');
    }
    onUpsert?.call(table);
    // A bulk upsert sends the union of the keys and fills a missing one with NULL, so mixed
    // key sets break `not null` columns such as `lectures.status` (#293).
    final keySets = {for (final r in rows) (r.keys.toList()..sort()).join(',')};
    if (keySets.length > 1) {
      throw Exception(
        'null value in column violates not-null constraint (code: 23502)',
      );
    }
    final key = onConflict == 'id' ? 'id' : 'card_id';
    if (rows.any((r) => rejectIds.contains(r[key]))) {
      throw Exception('row rejected');
    }
    if (oneLivePerUser.contains(table)) {
      final live = {
        for (final r in tables[table]?.values ?? const <Map<String, Object?>>[])
          if (r['deleted_at'] == null) r[key],
      };
      for (final row in rows) {
        final merged = {...?tables[table]?[row[key]], ...row};
        if (merged['deleted_at'] == null) live.add(row[key]);
      }
      final deleted = {
        for (final row in rows)
          if (row['deleted_at'] != null) row[key],
      };
      if (live.difference(deleted).length > 1) {
        throw Exception(
          'duplicate key value violates unique constraint (code: 23505)',
        );
      }
    }
    upserts.putIfAbsent(table, () => []).add(rows);
    for (final row in rows) {
      final existing = tables[table]?[row[key]] ?? const {};
      put(table, {...existing, ...row}, key: key);
    }
  }
}

void main() {
  late AppDatabase db;
  late FakeRemote remote;
  late SyncService sync;
  final t0 = DateTime.utc(2026, 12, 5, 10);

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    remote = FakeRemote();
    sync = SyncService(db, remote);
  });
  tearDown(() => db.close());

  Future<void> localCourse(
    String id,
    String name, {
    bool dirty = true,
    DateTime? updatedAt,
    String? folderPath,
  }) => db
      .into(db.courses)
      .insertOnConflictUpdate(
        CoursesCompanion.insert(
          id: id,
          name: name,
          // Manual: no course source, so these tests see only their own rows (#140 sources
          // have their own tests below).
          source: 'manual',
          folderPath: Value(folderPath),
          updatedAt: Value(updatedAt ?? t0),
          dirty: Value(dirty),
        ),
      );

  Future<CourseRow> course(String id) =>
      (db.select(db.courses)..where((c) => c.id.equals(id))).getSingle();

  group('push', () {
    test(
      'sends dirty rows without local-only columns and marks them clean',
      () async {
        await localCourse('c1', 'Algorithms', folderPath: r'C:\Courses\ADS');
        final result = await sync.syncOnce();

        expect(result.pushed, 1);
        final sent = remote.upserts['courses']!.single.single;
        expect(sent['name'], 'Algorithms');
        expect(sent.containsKey('folder_path'), isFalse);
        expect(sent.containsKey('dirty'), isFalse);
        expect(sent.containsKey('server_updated_at'), isFalse);
        expect(sent['updated_at'], '2026-12-05T10:00:00.000Z');
        expect((await course('c1')).dirty, isFalse);
      },
    );

    test(
      'a row with the default updated_at is marked clean after the push',
      () async {
        await db
            .into(db.courses)
            .insert(
              CoursesCompanion.insert(
                id: 'c1',
                name: 'Defaults',
                source: 'manual',
                dirty: const Value(true),
              ),
            );
        expect((await sync.syncOnce()).pushed, 1);
        expect((await course('c1')).dirty, isFalse);
        expect((await sync.syncOnce()).pushed, 0);
      },
    );

    test('clean rows are not pushed', () async {
      await localCourse('c1', 'Algorithms', dirty: false);
      expect((await sync.syncOnce()).pushed, 0);
      expect(remote.upserts, isEmpty);
    });

    test(
      'lectures push only app-owned columns, and status only pending/queued',
      () async {
        await db
            .into(db.lectures)
            .insert(
              LecturesCompanion.insert(
                id: 'l1',
                courseId: 'c1',
                sourceFileId: 's1',
                title: 'Heaps',
                outputLanguage: 'en',
                status: const Value('ready'),
                estimatedMinutes: const Value(68),
                suggestedTitle: const Value('Heaps and PQs'),
                dirty: const Value(true),
              ),
            );
        await sync.syncOnce();
        final sent = remote.upserts['lectures']!.single.single;
        expect(sent.keys.toSet(), {
          'id',
          'course_id',
          'source_file_id',
          'title',
          'order_index',
          'output_language',
          'created_at',
          'updated_at',
          'deleted_at',
        });
      },
    );

    test(
      'lectures with and without status go in one batch per key set (#293)',
      () async {
        final calls = <String>[];
        remote.onUpsert = calls.add;
        for (final (id, status) in [
          ('l1', 'ready'),
          ('l2', 'pending'),
          ('l3', 'failed'),
          ('l4', 'queued'),
        ]) {
          await db
              .into(db.lectures)
              .insert(
                LecturesCompanion.insert(
                  id: id,
                  courseId: 'c1',
                  sourceFileId: 's1',
                  title: 'Lecture $id',
                  outputLanguage: 'en',
                  status: Value(status),
                  dirty: const Value(true),
                ),
              );
        }
        final result = await sync.syncOnce();

        expect(result.pushed, 4);
        expect(result.failed, 0);
        // Two upserts (one per key set), no row-by-row retry.
        expect(calls.where((t) => t == 'lectures'), hasLength(2));
        final batches = remote.upserts['lectures']!;
        expect(
          [
            for (final b in batches) [for (final r in b) r['id']],
          ],
          [
            ['l1', 'l3'],
            ['l2', 'l4'],
          ],
        );
        expect(batches[0].every((r) => !r.containsKey('status')), isTrue);
        expect(
          [for (final r in batches[1]) r['status']],
          ['pending', 'queued'],
        );
        expect(
          await (db.select(
            db.lectures,
          )..where((l) => l.dirty.equals(true))).get(),
          isEmpty,
        );
      },
    );

    test('a rejected row only retries its own key set row by row', () async {
      final calls = <String>[];
      remote.onUpsert = calls.add;
      remote.rejectIds = {'l2'};
      for (final (id, status) in [
        ('l1', 'ready'),
        ('l2', 'pending'),
        ('l3', 'queued'),
      ]) {
        await db
            .into(db.lectures)
            .insert(
              LecturesCompanion.insert(
                id: id,
                courseId: 'c1',
                sourceFileId: 's1',
                title: 'Lecture $id',
                outputLanguage: 'en',
                status: Value(status),
                dirty: const Value(true),
              ),
            );
      }
      final result = await sync.syncOnce();

      expect(result.pushed, 2);
      expect(result.failed, 1);
      // l1 alone; l2 + l3 fail together, then l2 and l3 one by one.
      expect(calls.where((t) => t == 'lectures'), hasLength(4));
      final dirty = await (db.select(
        db.lectures,
      )..where((l) => l.dirty.equals(true))).get();
      expect([for (final l in dirty) l.id], ['l2']);
    });

    test('a queued lecture pushes its status', () async {
      await db
          .into(db.lectures)
          .insert(
            LecturesCompanion.insert(
              id: 'l1',
              courseId: 'c1',
              sourceFileId: 's1',
              title: 'Heaps',
              outputLanguage: 'en',
              status: const Value('queued'),
              dirty: const Value(true),
            ),
          );
      await sync.syncOnce();
      expect(remote.upserts['lectures']!.single.single['status'], 'queued');
    });

    test('JSON text columns are sent as JSON values', () async {
      await db
          .into(db.quizAttempts)
          .insert(
            QuizAttemptsCompanion.insert(
              id: 'a1',
              courseId: 'c1',
              startedAt: t0,
              answers: Value(
                jsonEncode([
                  {
                    'question_id': 'q1',
                    'chosen_option_id': 'a',
                    'correct': true,
                    'time_ms': 900,
                  },
                ]),
              ),
              score: const Value(1),
              dirty: const Value(true),
            ),
          );
      await sync.syncOnce();
      final sent = remote.upserts['quiz_attempts']!.single.single;
      expect(sent['answers'], isA<List<Object?>>());
      expect((sent['answers']! as List).single, containsPair('correct', true));
    });

    test('card states upsert on (user_id, card_id)', () async {
      await db
          .into(db.cardStates)
          .insert(
            CardStatesCompanion.insert(
              cardId: 'k1',
              state: 'new',
              due: t0,
              dirty: const Value(true),
            ),
          );
      await sync.syncOnce();
      final sent = remote.upserts['card_states']!.single.single;
      expect(sent['card_id'], 'k1');
      expect(sent['stability'], isNull);
    });

    test(
      'a rejected row stays dirty; the rest of the batch still goes through',
      () async {
        await localCourse('c1', 'Good');
        await localCourse('c2', 'Bad');
        remote.rejectIds = {'c2'};

        final result = await sync.syncOnce();
        expect(result.pushed, 1);
        expect(result.failed, 1);
        expect((await course('c1')).dirty, isFalse);
        expect((await course('c2')).dirty, isTrue);

        remote.rejectIds = {};
        expect((await sync.syncOnce()).pushed, 1);
        expect((await course('c2')).dirty, isFalse);
      },
    );

    test('a row edited during the push stays dirty', () async {
      await localCourse('c1', 'Old name');
      remote.onUpsert = (_) {
        remote.onUpsert = null;
        // The user edits the course while the request is in flight.
        localCourse(
          'c1',
          'New name',
          updatedAt: t0.add(const Duration(minutes: 1)),
        );
      };
      await sync.syncOnce();
      await Future<void>.delayed(Duration.zero);
      final row = await course('c1');
      expect(row.name, 'New name');
      expect(row.dirty, isTrue);
    });
  });

  group('pull', () {
    test('stores server rows, keeping local-only columns', () async {
      await localCourse(
        'c1',
        'Algorithms',
        dirty: false,
        folderPath: r'C:\ADS',
      );
      remote.put('courses', {
        'id': 'c1',
        'name': 'Algorithms and Data Structures',
        'code': 'ADS-101',
        'source': 'folder',
        'moodle_site_url': null,
        'moodle_course_id': null,
        'color': '#3B82F6',
        'updated_at': '2026-12-05T11:00:00.000Z',
      });
      remote.put('courses', {
        'id': 'c2',
        'name': 'Compilers',
        'source': 'manual',
        'updated_at': '2026-12-05T11:00:00.000Z',
      });

      expect((await sync.syncOnce()).pulled, 2);
      final c1 = await course('c1');
      expect(c1.name, 'Algorithms and Data Structures');
      expect(c1.folderPath, r'C:\ADS');
      expect(c1.dirty, isFalse);
      expect(c1.serverUpdatedAt, isNotNull);
      expect((await course('c2')).name, 'Compilers');
    });

    test('a newer unpushed local edit wins over an older server row', () async {
      remote.put('courses', {
        'id': 'c1',
        'name': 'Server name',
        'source': 'manual',
        'updated_at': '2026-12-05T09:00:00.000Z',
      });
      await localCourse('c1', 'Local name', updatedAt: t0); // 10:00, dirty

      await sync.syncOnce();
      expect((await course('c1')).name, 'Local name');
      expect(remote.tables['courses']!['c1']!['name'], 'Local name');
    });

    test('a newer server row wins over an older unpushed local edit', () async {
      remote.put('courses', {
        'id': 'c1',
        'name': 'Server name',
        'source': 'manual',
        'updated_at': '2026-12-05T11:00:00.000Z',
      });
      await localCourse('c1', 'Local name', updatedAt: t0); // 10:00, dirty

      await sync.syncOnce();
      final row = await course('c1');
      expect(row.name, 'Server name');
      expect(row.dirty, isFalse);
      expect(remote.upserts['courses'], isNull);
    });

    test(
      'server-owned lecture columns apply even over a newer local edit',
      () async {
        await db
            .into(db.lectures)
            .insert(
              LecturesCompanion.insert(
                id: 'l1',
                courseId: 'c1',
                sourceFileId: 's1',
                title: 'My title',
                outputLanguage: 'en',
                status: const Value('queued'),
                updatedAt: Value(t0),
                dirty: const Value(true),
              ),
            );
        remote.put('lectures', {
          'id': 'l1',
          'course_id': 'c1',
          'source_file_id': 's1',
          'title': 'L5.pdf',
          'order_index': 0,
          'output_language': 'en',
          'status': 'ready',
          'estimated_minutes': 68,
          'duration_sec': 3600,
          'suggested_title': 'Heaps',
          'updated_at': '2026-12-05T09:00:00.000Z',
        });

        await sync.syncOnce();
        final row = await (db.select(db.lectures)).getSingle();
        expect(row.title, 'My title');
        expect(row.estimatedMinutes, 68);
        expect(row.durationSec, 3600.0);
        expect(row.suggestedTitle, 'Heaps');
      },
    );

    test('a stale local edit cannot reset a ready lecture to queued', () async {
      await db
          .into(db.lectures)
          .insert(
            LecturesCompanion.insert(
              id: 'l1',
              courseId: 'c1',
              sourceFileId: 's1',
              title: 'Renamed offline',
              outputLanguage: 'en',
              status: const Value('queued'),
              updatedAt: Value(t0),
              dirty: const Value(true),
            ),
          );
      remote.put('lectures', {
        'id': 'l1',
        'course_id': 'c1',
        'source_file_id': 's1',
        'title': 'L5.pdf',
        'order_index': 0,
        'output_language': 'en',
        'status': 'ready',
        'updated_at': '2026-12-05T09:00:00.000Z',
      });

      await sync.syncOnce();
      final row = await db.select(db.lectures).getSingle();
      expect(row.status, 'ready');
      expect(row.title, 'Renamed offline');
      final sent = remote.upserts['lectures']!.single.single;
      expect(sent.containsKey('status'), isFalse);
      expect(remote.tables['lectures']!['l1']!['status'], 'ready');
    });

    for (final serverStatus in ['failed', 'ready']) {
      test(
        "a lecture set back to pending beats the server's $serverStatus (#100)",
        () async {
          // The live-run case: the server still says failed (or ready, for a changed file),
          // the app has sent the lecture back to pending and not pushed it yet.
          await db
              .into(db.lectures)
              .insert(
                LecturesCompanion.insert(
                  id: 'l1',
                  courseId: 'c1',
                  sourceFileId: 's1',
                  title: 'L5.pdf',
                  outputLanguage: 'en',
                  status: const Value('pending'),
                  updatedAt: Value(t0),
                  dirty: const Value(true),
                ),
              );
          remote.put('lectures', {
            'id': 'l1',
            'course_id': 'c1',
            'source_file_id': 's1',
            'title': 'L5.pdf',
            'order_index': 0,
            'output_language': 'en',
            'status': serverStatus,
            'error_code': serverStatus == 'failed' ? 'generation_failed' : null,
            'updated_at': '2026-12-05T09:00:00.000Z',
          });

          await sync.syncOnce();
          final row = await db.select(db.lectures).getSingle();
          expect(row.status, 'pending');
          final sent = remote.upserts['lectures']!.single.single;
          expect(sent['status'], 'pending');
          expect(remote.tables['lectures']!['l1']!['status'], 'pending');

          // The next round keeps it pending (no flip back).
          await sync.syncOnce();
          expect((await db.select(db.lectures).getSingle()).status, 'pending');
        },
      );
    }

    test(
      'study preferences sync both ways, rest days as a JSON array (#174)',
      () async {
        await db
            .into(db.studyPreferences)
            .insert(
              StudyPreferencesCompanion.insert(
                id: 'sp1',
                restDays: const Value('["sat","sun"]'),
                breakDates: const Value('["2026-12-24"]'),
                preferredTime: const Value('07:30'),
                dirty: const Value(true),
              ),
            );
        await sync.syncOnce();
        final sent = remote.upserts['study_preferences']!.single.single;
        expect(sent['rest_days'], ['sat', 'sun']);
        expect(sent['break_dates'], ['2026-12-24']); // jsonb, v10
        expect(sent['session_minutes'], 45);
        expect(sent['preferred_time'], '07:30');

        remote.put('study_preferences', {
          ...sent,
          'rest_days': ['mon'],
          'break_dates': ['2026-12-31', '2027-01-01'],
          'ai_advice': true,
          'updated_at': '2030-01-01T00:00:00+00:00',
        });
        await sync.syncOnce();
        final row = await db.select(db.studyPreferences).getSingle();
        expect(row.restDays, '["mon"]');
        expect(row.breakDates, '["2026-12-31","2027-01-01"]');
        expect(row.aiAdvice, isTrue);
      },
    );

    test('jsonb from the server is stored as text and readable by the repositories', () async {
      remote.put('notes', {
        'id': 'n1',
        'lecture_id': 'l1',
        'language': 'en',
        'content': {
          'summary': {'text': 'Heaps.', 'citations': <Object?>[]},
          'sections': <Object?>[],
        },
        'verified': true,
        'model': 'claude-sonnet-5-5',
        'generated_at': '2026-12-05T14:03:00.123456+00:00',
        'updated_at': '2026-12-05T14:03:00+00:00',
      });
      await sync.syncOnce();
      final note = await DriftNotesRepository(db).watchNote('l1').first;
      expect(note!.content.summary!.text, 'Heaps.');
      expect(note.generatedAt, DateTime.utc(2026, 12, 5, 14, 3, 0, 123, 456));
      expect(remote.upserts['notes'], isNull, reason: 'notes are pull-only');
    });

    test('concept links arrive, pull-only, and a server without them is skipped (#315)', () async {
      remote.missingTables = {'concept_links'};
      var result = await sync.syncOnce();
      expect(
        result.failed,
        0,
        reason: 'an optional table missing on the server is skipped',
      );

      remote.missingTables = {};
      remote.put('concept_links', {
        'id': 'x1',
        'course_id': 'c1',
        'from_lecture_id': 'l2',
        'from_concept_id': 'k1',
        'to_lecture_id': 'l1',
        'to_concept_id': 'k2',
        'type': 'prerequisite',
        'evidence': {'lecture_id': 'l2', 'slide': 3, 'quote': 'first'},
        'updated_at': '2026-12-06T01:00:00+00:00',
      });
      result = await sync.syncOnce();
      final link = await db.select(db.conceptLinks).getSingle();
      expect(link.type, 'prerequisite');
      expect(jsonDecode(link.evidence!), containsPair('slide', 3));
      expect(
        remote.upserts['concept_links'],
        isNull,
        reason: 'links are pull-only',
      );
    });

    test('soft deletes from the server arrive', () async {
      remote.put('flashcards', {
        'id': 'f1',
        'lecture_id': 'l1',
        'course_id': 'c1',
        'front': 'Q',
        'back': 'A',
        'bloom_level': 'remember',
        'citations': <Object?>[],
        'updated_at': '2026-12-05T09:00:00Z',
      });
      await sync.syncOnce();
      remote.put('flashcards', {
        ...remote.tables['flashcards']!['f1']!,
        'deleted_at': '2026-12-05T12:00:00Z',
      });
      await sync.syncOnce();
      final row = await db.select(db.flashcards).getSingle();
      expect(row.deletedAt, DateTime.utc(2026, 12, 5, 12));
    });

    test('pages through more rows than one page, and later rounds fetch only changes', () async {
      sync = SyncService(db, remote, pageSize: 2);
      for (var i = 0; i < 5; i++) {
        remote.put('courses', {
          'id': 'c$i',
          'name': 'Course $i',
          'source': 'manual',
          'updated_at': '2026-12-05T09:00:00Z',
        });
      }
      expect((await sync.syncOnce()).pulled, 5);
      expect(await db.select(db.courses).get(), hasLength(5));
      expect((await sync.syncOnce()).pulled, 0);

      remote.put('courses', {
        'id': 'c9',
        'name': 'Late',
        'source': 'manual',
        'updated_at': '2026-12-05T09:00:00Z',
      });
      expect((await sync.syncOnce()).pulled, 1);
    });
  });

  test('concurrent syncOnce calls share one round', () async {
    await localCourse('c1', 'A');
    final results = await Future.wait([sync.syncOnce(), sync.syncOnce()]);
    expect(identical(results[0], results[1]), isTrue);
    expect(remote.upserts['courses'], hasLength(1));
  });

  group('SyncController', () {
    test('retries with backoff while offline, then pushes offline changes', () {
      fakeAsync((async) {
        localCourse('c1', 'Made offline');
        async.flushMicrotasks();
        remote.offline = true;
        final controller = SyncController(
          sync,
          canSync: () => true,
          interval: const Duration(minutes: 1),
          minBackoff: const Duration(seconds: 5),
        )..start();

        async.elapse(const Duration(seconds: 1));
        expect(controller.failures, 1);
        async.elapse(const Duration(seconds: 5));
        expect(controller.failures, 2);
        async.elapse(const Duration(seconds: 10));
        expect(controller.failures, 3);

        remote.offline = false; // back online
        async.elapse(const Duration(seconds: 20));
        expect(controller.failures, 0);
        expect(remote.tables['courses']!['c1']!['name'], 'Made offline');
        controller.dispose();
      });
    });

    test('local changes trigger a debounced round; its own writes do not', () {
      fakeAsync((async) {
        final controller = SyncController(
          sync,
          canSync: () => true,
          interval: const Duration(hours: 1),
          debounce: const Duration(seconds: 2),
        );
        var rounds = 0;
        controller.results.listen((_) => rounds++);
        db.tableUpdates().listen((_) => controller.notifyLocalChange());
        controller.start();
        async.elapse(const Duration(seconds: 1));
        expect(rounds, 1);

        localCourse('c1', 'New');
        async.elapse(const Duration(seconds: 1));
        expect(rounds, 1, reason: 'debounced');
        async.elapse(const Duration(seconds: 2));
        expect(rounds, 2);
        expect(remote.tables['courses']!['c1'], isNotNull);

        // Marking the row clean was a write, but it happened during the round.
        async.elapse(const Duration(minutes: 5));
        expect(rounds, 2);
        controller.dispose();
      });
    });

    test('does nothing while signed out', () {
      fakeAsync((async) {
        localCourse('c1', 'A');
        async.flushMicrotasks();
        final controller = SyncController(sync, canSync: () => false)..start();
        async.elapse(const Duration(minutes: 5));
        expect(remote.upserts, isEmpty);
        controller.dispose();
      });
    });
  });
  group('study preferences made on two devices (#247)', () {
    Map<String, Object?> serverPrefs(String id, {int breakMinutes = 10}) => {
      'id': id,
      'session_minutes': 45,
      'break_minutes': breakMinutes,
      'rest_days': <Object?>[],
      'break_dates': <Object?>[],
      'preferred_time': null,
      'task_order': 'course_order',
      'mix': 'balanced',
      'adapt_to_activity': true,
      'ai_advice': false,
      'updated_at': '2026-12-05T09:00:00Z',
    };

    Future<void> localPrefs(String id, {required DateTime updatedAt}) => db
        .into(db.studyPreferences)
        .insert(
          StudyPreferencesCompanion.insert(
            id: id,
            breakMinutes: const Value(0),
            restDays: const Value('["sun"]'),
            updatedAt: Value(updatedAt),
            dirty: const Value(true),
          ),
        );

    Future<StudyPreferencesRow> prefs(String id) => (db.select(
      db.studyPreferences,
    )..where((r) => r.id.equals(id))).getSingle();

    setUp(() => remote.oneLivePerUser = {'study_preferences'});

    test(
      'a newer local row is merged into the server row, not rejected',
      () async {
        remote.put('study_preferences', serverPrefs('server'));
        await localPrefs('local', updatedAt: t0);

        final result = await sync.syncOnce();
        expect(result.failed, 0);

        final kept = await prefs('server');
        expect(kept.breakMinutes, 0, reason: 'the later edit wins');
        expect(kept.restDays, '["sun"]');
        expect(kept.deletedAt, isNull);
        expect(kept.dirty, isFalse);
        final dropped = await prefs('local');
        expect(dropped.deletedAt, isNotNull);
        expect(dropped.dirty, isFalse);

        final onServer = remote.tables['study_preferences']!;
        expect(onServer['server']!['break_minutes'], 0);
        expect(onServer['server']!['rest_days'], ['sun']);
        expect(onServer['local']!['deleted_at'], isNotNull);

        final next = await sync.syncOnce();
        expect(next.failed, 0);
        expect(next.pushed, 0);
      },
    );

    test('an older local row gives way to the server row', () async {
      remote.put(
        'study_preferences',
        serverPrefs('server', breakMinutes: 20)
          ..['updated_at'] = '2026-12-05T11:00:00Z',
      );
      await localPrefs('local', updatedAt: t0);

      expect((await sync.syncOnce()).failed, 0);
      expect((await prefs('server')).breakMinutes, 20);
      expect((await prefs('local')).deletedAt, isNotNull);
      expect(
        remote.tables['study_preferences']!['server']!['break_minutes'],
        20,
      );
    });

    test(
      'another device pushing between pull and push is resolved next round',
      () async {
        await localPrefs('local', updatedAt: t0);
        var raced = false;
        remote.onUpsert = (table) {
          if (table == 'study_preferences' && !raced) {
            raced = true;
            remote.put('study_preferences', serverPrefs('server'));
          }
        };

        expect(
          (await sync.syncOnce()).failed,
          1,
          reason: 'rejected, stays dirty',
        );
        expect((await prefs('local')).dirty, isTrue);

        expect((await sync.syncOnce()).failed, 0);
        expect((await prefs('server')).breakMinutes, 0);
        expect((await prefs('local')).deletedAt, isNotNull);
        final live = remote.tables['study_preferences']!.values.where(
          (r) => r['deleted_at'] == null,
        );
        expect(live.map((r) => r['id']), ['server']);
      },
    );

    test(
      'a single row, or rows the server never saw, are left alone',
      () async {
        await localPrefs('a', updatedAt: t0);
        await StudyPreferencesRepository.mergeDuplicates(db);
        expect((await prefs('a')).deletedAt, isNull);

        await localPrefs('b', updatedAt: t0);
        await StudyPreferencesRepository.mergeDuplicates(db);
        expect((await prefs('a')).deletedAt, isNull);
        expect((await prefs('b')).deletedAt, isNull);
      },
    );
  });

  group('course sources (#140)', () {
    Future<void> folderCourse(String id, {String? folderPath}) => db
        .into(db.courses)
        .insert(
          CoursesCompanion.insert(
            id: id,
            name: 'Databases',
            source: 'folder',
            folderPath: Value(folderPath),
            updatedAt: Value(t0),
            dirty: const Value(true),
          ),
        );

    test('a folder course pushes its first source after the course, without the folder', () async {
      await folderCourse('c1', folderPath: r'C:\Teams\DB');
      remote.onUpsert = (table) =>
          remote.upserts.putIfAbsent('order', () => []).add([
            {'table': table},
          ]);
      await sync.syncOnce();

      final order = [
        for (final b in remote.upserts['order']!) b.single['table'],
      ];
      expect(
        order.indexOf('courses'),
        lessThan(order.indexOf('course_sources')),
      );
      final sent = remote.upserts['course_sources']!.single.single;
      expect(sent['id'], firstSourceId('c1'));
      expect(sent['course_id'], 'c1');
      expect(sent['kind'], 'folder');
      expect(sent.containsKey('folder_path'), isFalse);
      final local = await db.select(db.courseSources).getSingle();
      expect(local.dirty, isFalse);
      expect(local.folderPath, r'C:\Teams\DB');
    });

    test('a source the server already has is not written again', () async {
      remote.put('courses', {
        'id': 'c1',
        'name': 'Databases',
        'code': null,
        'source': 'folder',
        'moodle_site_url': null,
        'moodle_course_id': null,
        'color': null,
        'updated_at': '2026-12-05T09:00:00.000Z',
      });
      remote.put('course_sources', {
        'id': firstSourceId('c1'),
        'course_id': 'c1',
        'kind': 'folder',
        'name': 'Teams: Databases',
        'moodle_site_url': null,
        'moodle_course_id': null,
        'updated_at': '2026-12-05T09:00:00.000Z',
      });
      await sync.syncOnce();

      expect(remote.upserts['course_sources'], isNull);
      expect(
        (await db.select(db.courseSources).getSingle()).name,
        'Teams: Databases',
      );
    });

    test('a server without course_sources: the rest still syncs, sources retry later', () async {
      remote.missingTables = {'course_sources'};
      await folderCourse('c1');
      final result = await sync.syncOnce();

      expect(remote.tables['courses']!.keys, ['c1']);
      expect(result.failed, 1);
      expect((await db.select(db.courseSources).getSingle()).dirty, isTrue);

      remote.missingTables = {};
      await sync.syncOnce();
      expect(remote.tables['course_sources']!.keys, [firstSourceId('c1')]);
    });

    test(
      'a source file without a course source does not send the column',
      () async {
        await db
            .into(db.sourceFiles)
            .insert(
              SourceFilesCompanion.insert(
                id: 'sf1',
                courseId: 'c1',
                origin: 'upload',
                fileName: 'a.pdf',
                mimeType: 'application/pdf',
                sizeBytes: 1,
                sha256: 'ab' * 32,
                fileModifiedAt: t0,
                dirty: const Value(true),
              ),
            );
        await db
            .into(db.sourceFiles)
            .insert(
              SourceFilesCompanion.insert(
                id: 'sf2',
                courseId: 'c1',
                courseSourceId: const Value('s1'),
                origin: 'folder',
                fileName: 'b.pdf',
                mimeType: 'application/pdf',
                sizeBytes: 1,
                sha256: 'cd' * 32,
                fileModifiedAt: t0,
                dirty: const Value(true),
              ),
            );
        await sync.syncOnce();

        // One batch per key set (#293): with and without course_source_id.
        expect(remote.upserts['source_files'], hasLength(2));
        final sent = {
          for (final b in remote.upserts['source_files']!)
            for (final r in b) r['id']: r,
        };
        expect(sent['sf1']!.containsKey('course_source_id'), isFalse);
        expect(sent['sf2']!['course_source_id'], 's1');
      },
    );

    test('a duplicate from the worker wins over a stale local edit and is never pushed back', () async {
      await db
          .into(db.lectures)
          .insert(
            LecturesCompanion.insert(
              id: 'l1',
              courseId: 'c1',
              sourceFileId: 'sf1',
              title: 'Curs 1',
              outputLanguage: 'en',
              status: const Value('queued'),
              updatedAt: Value(t0.add(const Duration(hours: 1))),
              dirty: const Value(true),
            ),
          );
      remote.put('lectures', {
        'id': 'l1',
        'course_id': 'c1',
        'source_file_id': 'sf1',
        'title': 'Curs 1',
        'order_index': 0,
        'status': 'duplicate',
        'duplicate_of': 'l0',
        'output_language': 'en',
        'updated_at': t0.toIso8601String(),
      });
      await sync.syncOnce();

      final row = await db.select(db.lectures).getSingle();
      expect(row.status, 'duplicate');
      expect(row.duplicateOf, 'l0');
      final pushed = remote.upserts['lectures']!.last.single;
      expect(pushed.containsKey('status'), isFalse);
      expect(pushed.containsKey('duplicate_of'), isFalse);
    });
  });
}
