import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/moodle/moodle_account.dart';
import 'package:study_app/core/moodle/moodle_client.dart';
import 'package:study_app/core/moodle/moodle_sync.dart';

/// Opt-in test against a real Moodle, e.g. the public sandbox:
///
/// ```
/// MOODLE_TEST_URL=https://sandbox.moodledemo.net MOODLE_TEST_USER=student \
/// MOODLE_TEST_PASSWORD=sandbox24 flutter test test/core/moodle/moodle_live_test.dart
/// ```
void main() {
  final url = Platform.environment['MOODLE_TEST_URL'];
  final user = Platform.environment['MOODLE_TEST_USER'];
  final password = Platform.environment['MOODLE_TEST_PASSWORD'];
  final skip = url == null || user == null || password == null
      ? 'set MOODLE_TEST_URL, MOODLE_TEST_USER and MOODLE_TEST_PASSWORD'
      : null;

  test(
    'signs in, lists courses and files, downloads one',
    () async {
      final service = MoodleAccountService(store: InMemoryMoodleTokenStore());
      addTearDown(service.dispose);
      final connection = await service.signIn(
        siteUrl: url!,
        username: user!,
        password: password!,
      );
      expect(connection.userFullName, isNotEmpty);
      final account = (await service.account())!;

      final client = MoodleClient(account.siteUrl);
      final courses = await client.courses(account.token, account.userId);
      // ignore: avoid_print
      print('${connection.siteName}: ${courses.length} courses');
      for (final course in courses) {
        final files = await client.courseFiles(account.token, course.id);
        // ignore: avoid_print
        print('  ${course.fullName}: ${files.length} files');
        if (files.isEmpty) continue;
        final dir = Directory.systemTemp.createTempSync('moodle_live');
        addTearDown(() => dir.deleteSync(recursive: true));
        final target = File('${dir.path}/${files.first.fileName}');
        await client.download(account.token, files.first.fileUrl, target);
        expect(target.lengthSync(), greaterThan(0));
        expect(files.first.fileUrl, isNot(contains(account.token)));
        return;
      }
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'syncs courses and files into the local database',
    () async {
      final accounts = MoodleAccountService(store: InMemoryMoodleTokenStore());
      addTearDown(accounts.dispose);
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dir = Directory.systemTemp.createTempSync('moodle_live_sync');
      addTearDown(() => dir.deleteSync(recursive: true));
      await accounts.signIn(
        siteUrl: url!,
        username: user!,
        password: password!,
      );

      final sync = MoodleSyncService(
        db,
        accounts,
        downloadDirectory: () async => dir,
      );
      final result = await sync.syncOnce();
      // ignore: avoid_print
      print(
        'synced ${result.courses} courses, ${result.newLectures} new lectures',
      );
      expect(result.error, isNull);
      expect(await db.select(db.courses).get(), hasLength(result.courses));
      expect(
        (await sync.syncOnce()).newLectures,
        0,
        reason: 'nothing new the second time',
      );
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
