// Sync against a real Supabase stack (the local one from `supabase start`). Skipped unless
// SUPABASE_TEST_URL, SUPABASE_TEST_ANON_KEY and SUPABASE_TEST_SERVICE_KEY are set:
//
//   cd app
//   SUPABASE_TEST_URL=http://127.0.0.1:54321 SUPABASE_TEST_ANON_KEY=... \
//   SUPABASE_TEST_SERVICE_KEY=... flutter test test/core/sync/supabase_sync_integration_test.dart
//
// Never point it at the hosted project: it creates a user.
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/repositories/drift_courses_repository.dart';
import 'package:study_app/core/db/repositories/drift_notes_repository.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/moodle/moodle_account.dart';
import 'package:study_app/core/moodle/moodle_client.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/core/sync/remote_store.dart';
import 'package:study_app/core/sync/sync_service.dart';
import 'package:study_app/features/sources/data/moodle_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _env = Platform.environment;
final _url = _env['SUPABASE_TEST_URL'];
final _anon = _env['SUPABASE_TEST_ANON_KEY'];
final _service = _env['SUPABASE_TEST_SERVICE_KEY'];

String _uuid(Random r) {
  String hex(int n) =>
      List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-8${hex(3)}-${hex(12)}';
}

void main() {
  final skip = (_url == null || _anon == null || _service == null)
      ? 'set SUPABASE_TEST_URL, SUPABASE_TEST_ANON_KEY and SUPABASE_TEST_SERVICE_KEY'
      : null;

  test(
    'two devices sync through Supabase, with worker writes in between',
    () async {
      final random = Random();
      final user = SupabaseClient(
        _url!,
        _anon!,
        authOptions: const AuthClientOptions(
          authFlowType: AuthFlowType.implicit,
        ),
      );
      final worker = SupabaseClient(_url!, _service!);
      final email = 'sync-${random.nextInt(1 << 32)}@example.com';
      await user.auth.signUp(email: email, password: 'test-pass-123');
      final userId = user.auth.currentUser!.id;
      addTearDown(() => worker.auth.admin.deleteUser(userId));

      final courseId = _uuid(random);
      final fileId = _uuid(random);
      final lectureId = _uuid(random);
      final now = DateTime.now().toUtc();

      // Device A works offline-first, then syncs.
      final deviceA = AppDatabase(NativeDatabase.memory());
      addTearDown(deviceA.close);
      final syncA = SyncService(deviceA, SupabaseRemoteStore(user));
      await deviceA
          .into(deviceA.courses)
          .insert(
            CoursesCompanion.insert(
              id: courseId,
              name: 'Algorithms',
              source: 'folder',
              folderPath: const Value(r'C:\Courses\ADS'),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
      await deviceA
          .into(deviceA.sourceFiles)
          .insert(
            SourceFilesCompanion.insert(
              id: fileId,
              courseId: courseId,
              origin: 'folder',
              fileName: 'L5.pdf',
              mimeType: 'application/pdf',
              sizeBytes: 1024,
              sha256: 'ab' * 32,
              fileModifiedAt: now,
              localPath: const Value(r'C:\Courses\ADS\L5.pdf'),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
      await deviceA
          .into(deviceA.lectures)
          .insert(
            LecturesCompanion.insert(
              id: lectureId,
              courseId: courseId,
              sourceFileId: fileId,
              title: 'L5.pdf',
              outputLanguage: 'en',
              status: const Value('queued'),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
      final first = await syncA.syncOnce();
      expect(first.failed, 0);
      expect(first.pushed, 3);

      // The worker processes the lecture with the service role.
      await worker
          .from('lectures')
          .update({
            'status': 'ready',
            'estimated_minutes': 68,
            'slide_count': 34,
            'suggested_title': 'Heaps and Priority Queues',
            'processed_at': now.toIso8601String(),
          })
          .eq('id', lectureId);
      await worker.from('notes').insert({
        'user_id': userId,
        'lecture_id': lectureId,
        'language': 'en',
        'content': {
          'summary': {'text': 'Heaps.', 'citations': <Object?>[]},
          'sections': <Object?>[],
        },
        'verified': true,
        'model': 'claude-sonnet-5-5',
        'generated_at': now.toIso8601String(),
      });

      // Meanwhile device A renames the lecture (still "queued" locally).
      await (deviceA.update(
        deviceA.lectures,
      )..where((l) => l.id.equals(lectureId))).write(
        LecturesCompanion(
          title: const Value('Lecture 5: Heaps'),
          updatedAt: Value(DateTime.now().toUtc()),
          dirty: const Value(true),
        ),
      );
      final second = await syncA.syncOnce();
      expect(second.failed, 0);

      final lectureA = (await DriftCoursesRepository(
        deviceA,
      ).watchLectures(courseId).first).single;
      expect(lectureA.title, 'Lecture 5: Heaps');
      expect(lectureA.estimatedMinutes, 68);
      expect(lectureA.suggestedTitle, 'Heaps and Priority Queues');
      final note = await DriftNotesRepository(deviceA)
          .watchNote(lectureId)
          .first;
      expect(note!.content.summary!.text, 'Heaps.');

      // The server kept the worker's status and the app's title.
      final serverLecture = await user
          .from('lectures')
          .select()
          .eq('id', lectureId)
          .single();
      expect(serverLecture['status'], 'ready');
      expect(serverLecture['title'], 'Lecture 5: Heaps');

      // Device B starts empty and gets everything, without device A's local paths.
      final deviceB = AppDatabase(NativeDatabase.memory());
      addTearDown(deviceB.close);
      final pulled = await SyncService(
        deviceB,
        SupabaseRemoteStore(user),
      ).syncOnce();
      expect(pulled.pulled, 4);
      final lectureB = (await DriftCoursesRepository(
        deviceB,
      ).watchLectures(courseId).first).single;
      expect(lectureB.status, LectureStatus.ready);
      expect(lectureB.title, 'Lecture 5: Heaps');
      final courseB = await DriftCoursesRepository(deviceB)
          .watchCourse(courseId)
          .first;
      expect(courseB!.folderPath, isNull);
      expect(await deviceB.select(deviceB.sourceFiles).getSingle(), isNotNull);
    },
    skip: skip,
  );

  test('a generated study plan syncs and passes the server checks', () async {
    final random = Random();
    final user = SupabaseClient(
      _url!,
      _anon!,
      authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
    );
    final worker = SupabaseClient(_url!, _service!);
    await user.auth.signUp(
      email: 'plan-${random.nextInt(1 << 32)}@example.com',
      password: 'test-pass-123',
    );
    final userId = user.auth.currentUser!.id;
    addTearDown(() => worker.auth.admin.deleteUser(userId));

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final courseId = _uuid(random);
    final fileId = _uuid(random);
    await db
        .into(db.courses)
        .insert(
          CoursesCompanion.insert(
            id: courseId,
            name: 'Algorithms',
            source: 'manual',
            dirty: const Value(true),
          ),
        );
    await db
        .into(db.sourceFiles)
        .insert(
          SourceFilesCompanion.insert(
            id: fileId,
            courseId: courseId,
            origin: 'upload',
            fileName: 'L1.pdf',
            mimeType: 'application/pdf',
            sizeBytes: 1,
            sha256: 'cd' * 32,
            fileModifiedAt: DateTime.now().toUtc(),
            dirty: const Value(true),
          ),
        );
    for (var i = 0; i < 2; i++) {
      await db
          .into(db.lectures)
          .insert(
            LecturesCompanion.insert(
              id: _uuid(random),
              courseId: courseId,
              sourceFileId: fileId,
              title: 'L$i',
              orderIndex: Value(i),
              outputLanguage: 'en',
              dirty: const Value(true),
            ),
          );
    }

    final plans = StudyPlanRepository(db, random: random);
    final today = CalendarDate.of(DateTime.now());
    final plan = await plans.savePlan(
      courseId: courseId,
      examDate: today.addDays(7),
      hoursPerDay: const WeeklyHours(mon: 2, tue: 1.5, wed: 2, sat: 4),
    );
    await plans.setTaskDone(plan.tasks.first.id, done: true); // regenerates

    final sync = SyncService(db, SupabaseRemoteStore(user));
    final result = await sync.syncOnce();
    expect(result.failed, 0);

    final serverPlans = await user.from('study_plans').select();
    expect(serverPlans, hasLength(1));
    expect(serverPlans.single['hours_per_day'], containsPair('sat', 4));
    // Contract v4 (#93): the goal columns travel with the plan.
    expect(serverPlans.single['goal'], 'exam');
    expect(serverPlans.single['exam_date'], isNotNull);
    expect(serverPlans.single['target_date'], isNull);
    final serverTasks = await user
        .from('study_tasks')
        .select()
        .isFilter('deleted_at', null);
    final localLive = (await plans.watchPlan(courseId).first)!.tasks;
    expect(serverTasks, hasLength(localLive.length));
    expect(serverTasks.where((t) => t['done_at'] != null), hasLength(1));
  }, skip: skip);

  test('a Moodle account is linked to one Sparq account and pulled to devices (#338)', () async {
    final random = Random();
    Future<(SupabaseClient, String)> newUser() async {
      final client = SupabaseClient(
        _url!,
        _anon!,
        authOptions: const AuthClientOptions(
          authFlowType: AuthFlowType.implicit,
        ),
      );
      final email = 'moodle-${random.nextInt(1 << 32)}@example.com';
      await client.auth.signUp(email: email, password: 'test-pass-123');
      final id = client.auth.currentUser!.id;
      final admin = SupabaseClient(_url!, _service!);
      addTearDown(() => admin.auth.admin.deleteUser(id));
      return (client, id);
    }

    MoodleAccountLinker linkerFor(SupabaseClient c) =>
        SupabaseMoodleAccountLinker(
          (function, params) => c.rpc<Object?>(function, params: params),
          signedIn: () => c.auth.currentSession != null,
        );

    final (alice, _) = await newUser();
    final (bob, _) = await newUser();
    // A Moodle user id no other test run uses, on a made-up site.
    final moodleUserId = 1 + random.nextInt(1 << 30);
    final identity = MoodleIdentity(
      siteUrl: 'https://moodle.example.edu',
      moodleUserId: moodleUserId,
      username: 'alice',
      siteName: 'Example Moodle',
      fullName: 'Alice A',
    );

    await linkerFor(alice).link(identity);

    // Alice's device pulls the link; the push side never sends it.
    final device = AppDatabase(NativeDatabase.memory());
    addTearDown(device.close);
    final sync = SyncService(device, SupabaseRemoteStore(alice));
    final result = await sync.syncOnce();
    expect(result.failed, 0);
    final local = await device.select(device.moodleAccounts).getSingle();
    expect(local.moodleUserId, moodleUserId);
    expect(local.username, 'alice');
    expect(local.deletedAt, isNull);

    // Bob can neither see nor take Alice's Moodle account.
    expect(await bob.from('moodle_accounts').select(), isEmpty);
    await expectLater(
      linkerFor(bob).link(identity),
      throwsA(
        isA<MoodleException>().having(
          (e) => e.code,
          'code',
          MoodleErrorCode.accountTaken,
        ),
      ),
    );
    // Writing the table directly is refused too.
    await expectLater(
      bob.from('moodle_accounts').insert({
        'site_url': 'https://moodle.example.edu',
        'moodle_user_id': moodleUserId,
        'username': 'bob',
      }),
      throwsA(isA<PostgrestException>()),
    );

    // Alice disconnects: the device pulls the soft delete, and Bob may link it now.
    await linkerFor(alice).unlink();
    await sync.syncOnce();
    final after = await device.select(device.moodleAccounts).getSingle();
    expect(after.deletedAt, isNotNull);
    await linkerFor(bob).link(identity);
    expect(await bob.from('moodle_accounts').select(), hasLength(1));
  }, skip: skip);
}
