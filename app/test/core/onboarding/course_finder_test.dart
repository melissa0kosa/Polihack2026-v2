import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/onboarding/course_finder.dart';
import 'package:study_app/core/onboarding/subject_matcher.dart';

void main() {
  late AppDatabase db;
  late Directory root;
  late String personal;
  late String teamLib;
  late String watchedLib;
  late String regOutput;

  String dir(String rel) => (Directory(
    '${root.path}${Platform.pathSeparator}$rel',
  )..createSync(recursive: true)).path;

  CourseFinder finder({bool windows = true}) => CourseFinder(
    db,
    run: (exe, args) async {
      expect(exe, 'reg');
      expect(args, contains('MountPoint'));
      return regOutput;
    },
    environment: {'OneDriveCommercial': personal},
    isWindows: windows,
  );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    root = Directory.systemTemp.createTempSync('finder');
    personal = dir('OneDrive - Uni');
    teamLib = dir(
      'Uni${Platform.pathSeparator}Fundamental Algorithms - Documents',
    );
    dir(
      'Uni${Platform.pathSeparator}Fundamental Algorithms - Documents${Platform.pathSeparator}Lectures',
    );
    dir(
      'Uni${Platform.pathSeparator}Fundamental Algorithms - Documents${Platform.pathSeparator}.hidden',
    );
    watchedLib = dir('Uni${Platform.pathSeparator}Physics - Documents');
    regOutput =
        '''

HKEY_CURRENT_USER\\Software\\SyncEngines\\Providers\\OneDrive\\Personal
    MountPoint    REG_SZ    $personal

HKEY_CURRENT_USER\\Software\\SyncEngines\\Providers\\OneDrive\\abc123
    MountPoint    REG_SZ    $teamLib

HKEY_CURRENT_USER\\Software\\SyncEngines\\Providers\\OneDrive\\def456
    MountPoint    REG_SZ    $watchedLib

HKEY_CURRENT_USER\\Software\\SyncEngines\\Providers\\OneDrive\\gone
    MountPoint    REG_SZ    ${root.path}${Platform.pathSeparator}Deleted - Documents

End of search: 4 match(es) found.
''';
    await db
        .into(db.courses)
        .insert(
          CoursesCompanion.insert(
            id: 'af',
            name: 'Algoritmi Fundamentali / Fundamental Algorithms',
            code: const Value('AF'),
            source: 'moodle',
          ),
        );
    await db
        .into(db.courses)
        .insert(
          CoursesCompanion.insert(
            id: 'phys',
            name: 'Physics',
            source: 'folder',
            folderPath: Value(watchedLib),
          ),
        );
    for (var i = 0; i < 3; i++) {
      await db
          .into(db.lectures)
          .insert(
            LecturesCompanion.insert(
              id: 'l$i',
              courseId: 'af',
              sourceFileId: 's$i',
              title: 'L$i',
              outputLanguage: 'en',
            ),
          );
    }
  });

  tearDown(() async {
    await db.close();
    root.deleteSync(recursive: true);
  });

  test('synced libraries and their folders, without the personal OneDrive, missing or watched ones', () async {
    final folders = await finder().syncedFolders();
    expect(folders, [
      teamLib,
      '$teamLib${Platform.pathSeparator}Lectures',
      watchedLib,
    ]);
  });

  test(
    'candidates: courses with lecture counts, plus unwatched synced folders',
    () async {
      final c = await finder().candidates();
      final af = c.singleWhere((x) => x.courseId == 'af');
      expect(af.source, MatchSource.moodle);
      expect(af.lectureCount, 3);
      expect(af.code, 'AF');
      final synced = c
          .where((x) => x.source == MatchSource.syncedFolder)
          .toList();
      expect(synced.map((x) => x.name), [
        'Fundamental Algorithms',
        'Fundamental Algorithms Lectures',
      ]);
      expect(
        synced.any((x) => x.path == watchedLib),
        isFalse,
        reason: 'already watched',
      );
    },
  );

  test(
    'find ranks the imported course first, then the Teams folders',
    () async {
      final r = await finder().find('fundamental algorithms');
      expect(r.first.candidate.courseId, 'af');
      expect(
        r.skip(1).every((m) => m.candidate.source == MatchSource.syncedFolder),
        isTrue,
      );
      expect(
        (await finder().find('physics')).single.candidate.courseId,
        'phys',
      );
    },
  );

  test('no registry output, or not Windows: courses only', () async {
    regOutput = '';
    expect(
      (await finder().candidates()).every(
        (c) => c.source != MatchSource.syncedFolder,
      ),
      isTrue,
    );
    expect(await finder(windows: false).syncedFolders(), isEmpty);
  });

  test('deleted courses are not offered', () async {
    await (db.update(db.courses)..where((c) => c.id.equals('af'))).write(
      CoursesCompanion(deletedAt: Value(DateTime.utc(2026))),
    );
    final r = await finder().find('fundamental algorithms');
    expect(r.any((m) => m.candidate.courseId == 'af'), isFalse);
  });
}
