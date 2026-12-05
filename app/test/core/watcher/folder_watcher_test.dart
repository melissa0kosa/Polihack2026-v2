import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/watcher/folder_watcher.dart';
import 'package:study_app/core/watcher/parent_folders.dart';
import 'package:study_app/features/sources/data/watched_folders.dart';

void main() {
  late Directory root;
  late AppDatabase db;
  late Map<String, StreamController<String>> events;
  late FolderWatcherService watcher;

  /// Libraries OneDrive "syncs" in a test (none by default).
  late List<String> libraries;

  /// Where the picked parent folders are kept (outside [root]).
  late Directory state;

  FolderWatcherService create({int seed = 7}) => FolderWatcherService(
    db,
    events: (folder) =>
        (events[folder] = StreamController<String>.broadcast()).stream,
    settleDelay: const Duration(milliseconds: 40),
    recheckInterval: const Duration(milliseconds: 100),
    random: Random(seed),
    syncedLibraries: () async => libraries,
    parentFolders: ParentFolders(directory: () async => state),
  );

  setUp(() {
    root = Directory.systemTemp.createTempSync('watcher_test');
    state = Directory.systemTemp.createTempSync('watcher_state');
    db = AppDatabase(NativeDatabase.memory());
    events = {};
    libraries = [];
    watcher = create();
  });

  tearDown(() async {
    await watcher.dispose();
    await db.close();
    root.deleteSync(recursive: true);
    state.deleteSync(recursive: true);
  });

  String dir(String name) => (Directory(
    '${root.path}${Platform.pathSeparator}$name',
  )..createSync(recursive: true)).path;

  File write(String folder, String name, [String content = 'slides']) {
    final f = File('$folder${Platform.pathSeparator}$name')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    return f;
  }

  Future<List<LectureRow>> lectures() =>
      (db.select(db.lectures)
            ..where((l) => l.deletedAt.isNull())
            ..orderBy([(l) => OrderingTerm(expression: l.orderIndex)]))
          .get();

  /// Lets the system deliver file events, then waits until the watcher has imported
  /// everything (#123: a fixed sleep was too short on a busy machine).
  Future<void> settle() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await watcher.idle;
  }

  group('adding folders', () {
    test(
      'a folder becomes a course and its lecture files become pending lectures',
      () async {
        final algo = dir('Algorithms');
        write(algo, 'Lecture 10.pdf', 'ten');
        write(algo, 'Lecture 2.pptx', 'two');
        write(algo, 'week3${Platform.pathSeparator}Lecture 3.mp3', 'three');
        write(algo, 'notes.txt');
        write(algo, r'~$Lecture 2.pptx', 'lock');
        write(algo, 'draft.pdf.crdownload');
        write(algo, '.hidden${Platform.pathSeparator}secret.pdf', 'x');
        write(algo, 'empty.pdf', '');

        await watcher.start();
        await watcher.addFolder('$algo${Platform.pathSeparator}');
        await settle();

        final course = await db.select(db.courses).getSingle();
        expect(course.name, 'Algorithms');
        expect(course.source, 'folder');
        expect(course.folderPath, algo);
        expect(course.dirty, isTrue);

        final ls = await lectures();
        expect(ls.map((l) => l.title), [
          'Lecture 2.pptx',
          'Lecture 10.pdf',
          'Lecture 3.mp3', // sorted by path: week3\ comes after the top-level files
        ]);
        expect(ls.map((l) => l.orderIndex), [0, 1, 2]);
        expect(
          ls.every(
            (l) => l.status == 'pending' && l.dirty && l.courseId == course.id,
          ),
          isTrue,
        );

        final files = await db.select(db.sourceFiles).get();
        final pptx = files.singleWhere((f) => f.fileName == 'Lecture 2.pptx');
        expect(pptx.origin, 'folder');
        expect(pptx.mimeType, contains('presentationml'));
        expect(pptx.sizeBytes, 3);
        expect(
          pptx.sha256,
          '3fc4ccfe745870e2c0d99f71f30ff0656c8dedd41cc1d7d3d376b0dbe685e2f3',
        );
        expect(pptx.localPath, endsWith('Lecture 2.pptx'));
        expect(pptx.lectureId, ls.first.id);
        expect(ls.first.sourceFileId, pptx.id);
      },
    );

    test(
      'duplicates, nested folders and missing folders are refused',
      () async {
        final algo = dir('Algorithms');
        dir('Algorithms${Platform.pathSeparator}Week 1');
        await watcher.addFolder(algo);

        await expectLater(
          watcher.addFolder(algo.toUpperCase()),
          throwsA(
            isA<FolderException>().having(
              (e) => e.code,
              'code',
              FolderErrorCode.alreadyWatched,
            ),
          ),
        );
        await expectLater(
          watcher.addFolder('$algo${Platform.pathSeparator}Week 1'),
          throwsA(
            isA<FolderException>()
                .having((e) => e.code, 'code', FolderErrorCode.insideWatched)
                .having((e) => e.containedIn, 'containedIn', algo),
          ),
        );
        await expectLater(
          watcher.addFolder('${root.path}${Platform.pathSeparator}nope'),
          throwsA(
            isA<FolderException>().having(
              (e) => e.code,
              'code',
              FolderErrorCode.notFound,
            ),
          ),
        );
        await expectLater(
          watcher.addFolder('   '),
          throwsA(
            isA<FolderException>().having(
              (e) => e.code,
              'code',
              FolderErrorCode.notFound,
            ),
          ),
        );
        expect(await db.select(db.courses).get(), hasLength(1));
      },
    );

    test('watchFolders lists folders with lecture counts and status', () async {
      final algo = dir('Algorithms');
      final bio = dir('biology');
      write(algo, 'a.pdf', 'a');
      write(algo, 'b.pdf', 'b');
      await watcher.start();
      await watcher.addFolder(bio);
      await watcher.addFolder(algo);
      await settle();

      var folders = await watcher.watchFolders().first;
      expect(folders.map((f) => f.name), ['Algorithms', 'biology']);
      expect(folders.map((f) => f.lectureCount), [2, 0]);
      expect(folders.every((f) => f.status == FolderStatus.watching), isTrue);

      Directory(bio).deleteSync();
      folders = await watcher.watchFolders().first;
      expect(folders.last.status, FolderStatus.missing);
      expect(watcher.isDemo, isFalse);
    });

    test('removing a folder keeps its course and lectures', () async {
      final algo = dir('Algorithms');
      write(algo, 'a.pdf');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();
      final id = (await watcher.watchFolders().first).single.id;
      await db
          .into(db.courseSources)
          .insert(
            CourseSourcesCompanion.insert(
              id: 'src',
              courseId: id,
              kind: 'folder',
              name: 'Algorithms',
              folderPath: Value(algo),
            ),
          );

      await watcher.removeFolder(id);
      expect(await watcher.watchFolders().first, isEmpty);
      final source = await db.select(db.courseSources).getSingle();
      expect(
        source.folderPath,
        isNull,
        reason: 'unlinked on this device (#140)',
      );
      expect(source.deletedAt, isNull);
      expect(source.dirty, isFalse, reason: 'nothing to sync');
      expect(await lectures(), hasLength(1));
      expect((await db.select(db.courses).getSingle()).deletedAt, isNull);

      // Events after removing are ignored.
      write(algo, 'b.pdf', 'b');
      events[algo]?.add('$algo${Platform.pathSeparator}b.pdf');
      await settle();
      expect(await lectures(), hasLength(1));
    });

    test('re-adding a removed folder reuses its course, without duplicate lectures', () async {
      final algo = dir('Algorithms');
      write(algo, 'a.pdf');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();
      final course = await db.select(db.courses).getSingle();
      await watcher.removeFolder(course.id);

      await watcher.addFolder(algo);
      await settle();
      expect((await db.select(db.courses).getSingle()).id, course.id);
      expect(await lectures(), hasLength(1));
    });
  });

  group('watching', () {
    test('a new file appears as a lecture once it stops changing', () async {
      final algo = dir('Algorithms');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();

      final f = write(algo, 'L1.pdf', 'part');
      events[algo]!.add(f.path);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      f.writeAsStringSync('part and the rest'); // still downloading
      events[algo]!.add(f.path);
      await settle();

      final l = (await lectures()).single;
      expect(l.title, 'L1.pdf');
      final file = await db.select(db.sourceFiles).getSingle();
      expect(file.sizeBytes, 'part and the rest'.length);
    });

    test('temp and unsupported files are ignored', () async {
      final algo = dir('Algorithms');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();
      for (final name in [
        r'~$deck.pptx',
        'x.tmp',
        'y.pdf.part',
        'notes.docx',
        '.DS_Store',
      ]) {
        events[algo]!.add(write(algo, name).path);
      }
      await settle();
      expect(await lectures(), isEmpty);
    });

    test('a copy of a file is not a second lecture', () async {
      final algo = dir('Algorithms');
      write(algo, 'L1.pdf', 'same');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();
      events[algo]!.add(write(algo, 'L1 (1).pdf', 'same').path);
      await settle();
      expect(await lectures(), hasLength(1));
      // The copy is recorded on the same lecture (contracts §2.2, #140).
      final files = await db.select(db.sourceFiles).get();
      expect(
        files.map((f) => f.fileName),
        unorderedEquals(['L1.pdf', 'L1 (1).pdf']),
      );
      expect(files.map((f) => f.lectureId).toSet(), hasLength(1));
      // A rescan does not add it again.
      events[algo]!.add('$algo${Platform.pathSeparator}L1 (1).pdf');
      await settle();
      expect(await db.select(db.sourceFiles).get(), hasLength(2));
    });

    test(
      'a moved copy updates its own record, not a third one (#140)',
      () async {
        final algo = dir('Algorithms');
        write(algo, 'L1.pdf', 'same');
        await watcher.start();
        await watcher.addFolder(algo);
        await settle();
        final copy = write(algo, 'L1 (1).pdf', 'same');
        events[algo]!.add(copy.path);
        await settle();
        final moved = copy.renameSync(
          '$algo${Platform.pathSeparator}Heaps.pdf',
        );
        events[algo]!.add(moved.path);
        await settle();

        final files = await db.select(db.sourceFiles).get();
        expect(
          files.map((f) => f.fileName),
          unorderedEquals(['L1.pdf', 'Heaps.pdf']),
        );
        expect(await lectures(), hasLength(1));
      },
    );

    test('a renamed file keeps its lecture and gets the new path', () async {
      final algo = dir('Algorithms');
      final f = write(algo, 'L1.pdf', 'content');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();
      final renamed = f.renameSync('$algo${Platform.pathSeparator}Heaps.pdf');
      events[algo]!.add(renamed.path);
      await settle();
      expect(await lectures(), hasLength(1));
      final file = await db.select(db.sourceFiles).getSingle();
      expect(file.localPath, renamed.path);
      expect(file.fileName, 'Heaps.pdf');
    });

    test('a changed file sends its lecture back to pending', () async {
      final algo = dir('Algorithms');
      final f = write(algo, 'L1.pdf', 'v1');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();
      await (db.update(db.lectures)).write(
        const LecturesCompanion(status: Value('ready'), dirty: Value(false)),
      );

      f.writeAsStringSync('version 2');
      events[algo]!.add(f.path);
      await settle();
      final l = (await lectures()).single;
      expect(l.status, 'pending');
      expect(l.dirty, isTrue);
      expect((await db.select(db.sourceFiles).getSingle()).sizeBytes, 9);
    });

    test('new lectures go after existing ones', () async {
      final algo = dir('Algorithms');
      write(algo, 'b.pdf', 'b');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();
      final a = write(algo, 'a.pdf', 'a');
      final c = write(algo, 'c.pdf', 'c');
      events[algo]!
        ..add(a.path)
        ..add(c.path);
      await settle();
      expect((await lectures()).map((l) => l.orderIndex), [0, 1, 2]);
    });

    test('a watcher error marks the folder as failing', () async {
      final algo = dir('Algorithms');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();
      events[algo]!.addError(const FileSystemException('denied'));
      await settle();
      final f = (await watcher.watchFolders().first).single;
      expect(f.status, isNot(FolderStatus.missing));
    });
  });

  group('restart', () {
    test('files added while the app was closed are picked up on start, unchanged ones are not re-added', () async {
      final algo = dir('Algorithms');
      write(algo, 'a.pdf', 'a');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();
      await watcher.dispose();

      write(algo, 'b.pdf', 'b');
      watcher = create();
      await watcher.start();
      await settle();

      expect((await lectures()).map((l) => l.title), ['a.pdf', 'b.pdf']);
      expect(events.keys, contains(algo), reason: 'watching again');
      events[algo]!.add(write(algo, 'c.pdf', 'c').path);
      await settle();
      expect(await lectures(), hasLength(3));
    });

    test('a missing folder is watched again once it comes back', () async {
      final algo = dir('Algorithms');
      await watcher.start();
      await watcher.addFolder(algo);
      await settle();
      await watcher.dispose();
      Directory(algo).deleteSync(recursive: true);

      watcher = create();
      events.clear();
      await watcher.start();
      expect(events, isEmpty);
      expect(
        (await watcher.watchFolders().first).single.status,
        FolderStatus.missing,
      );

      write(dir('Algorithms'), 'back.pdf', 'b');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect((await lectures()).single.title, 'back.pdf');
      expect(events.keys, contains(algo));
    });

    test('a folder synced from another device reuses that course', () async {
      await db
          .into(db.courses)
          .insert(
            CoursesCompanion.insert(
              id: 'remote',
              name: 'Algorithms',
              source: 'folder',
            ),
          );
      final algo = dir('Algorithms');
      await watcher.addFolder(algo);
      expect((await db.select(db.courses).getSingle()).folderPath, algo);
    });
  });

  group('the folder all Teams libraries are synced into (#148)', () {
    final sep = Platform.pathSeparator;
    late String teams, networks, ps;

    setUp(() {
      teams = dir('Teams');
      networks = dir('Teams${sep}Computer Networks 2026-2027 - General');
      ps = dir('Teams${sep}PS IE2 - General');
      libraries = [networks, ps];
      write(networks, 'Curs 1.pdf', 'n1');
      write(ps, 'Curs 1.pdf', 'p1');
      write(ps, 'Lab${sep}Lab 1.pdf', 'p2');
    });

    Future<Map<String, String?>> coursePaths() async => {
      for (final c in await db.select(db.courses).get()) c.name: c.folderPath,
    };

    test('picking it makes one course per team folder', () async {
      dir('Teams$sep.hidden');
      write(dir('Teams${sep}Meetings'), 'notes.pdf', 'm'); // not a library
      await watcher.start();
      await watcher.addFolder(teams);
      await settle();

      expect(await coursePaths(), {
        'Computer Networks 2026-2027 - General': networks,
        'PS IE2 - General': ps,
      });
      final courses = {
        for (final c in await db.select(db.courses).get()) c.id: c.name,
      };
      final byCourse = <String, List<String>>{};
      for (final l in await lectures()) {
        (byCourse[courses[l.courseId]!] ??= []).add(l.title);
      }
      expect(byCourse, {
        'Computer Networks 2026-2027 - General': ['Curs 1.pdf'],
        'PS IE2 - General': ['Curs 1.pdf', 'Lab 1.pdf'],
      });
    });

    test('a team folder added later becomes a course by itself', () async {
      await watcher.start();
      await watcher.addFolder(teams);
      await settle();

      final os = dir('Teams${sep}Operating Systems - General');
      write(os, 'Curs 1.pdf', 'o1');
      libraries = [...libraries, os]; // OneDrive syncs a new team
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await settle();
      expect((await coursePaths())['Operating Systems - General'], os);
      expect(await lectures(), hasLength(4));
    });

    test('an unlinked team folder is not added back, until the parent is picked again', () async {
      await watcher.start();
      await watcher.addFolder(teams);
      await settle();
      final psCourse = (await watcher.watchFolders().first).firstWhere(
        (f) => f.path == ps,
      );

      await watcher.removeFolder(psCourse.id);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await settle();
      expect((await coursePaths())['PS IE2 - General'], isNull);

      await watcher.addFolder(teams);
      await settle();
      expect((await coursePaths())['PS IE2 - General'], ps);
      expect(
        (await db.select(db.courses).get()).length,
        2,
        reason: 'the unlinked course is reused',
      );
    });

    test('team folders already watched stay as they are', () async {
      await watcher.start();
      await watcher.addFolder(ps);
      await settle();
      final before = await db.select(db.courses).getSingle();

      await watcher.addFolder(teams);
      await settle();
      final courses = await db.select(db.courses).get();
      expect(courses, hasLength(2));
      expect(courses.where((c) => c.id == before.id).single.folderPath, ps);
      expect(await lectures(), hasLength(3));
    });

    test('the parent folder is remembered after a restart', () async {
      await watcher.start();
      await watcher.addFolder(teams);
      await settle();
      await watcher.dispose();

      final os = dir('Teams${sep}Operating Systems - General');
      libraries = [...libraries, os];
      watcher = create(seed: 8); // a new app run makes new ids
      await watcher.start();
      await settle();
      expect((await coursePaths())['Operating Systems - General'], os);
    });

    test(
      'a folder that does not hold synced libraries is still one course',
      () async {
        libraries = [];
        await watcher.addFolder(teams);
        expect(await coursePaths(), {'Teams': teams});
      },
    );
  });

  test('nested watched folders own their own files', () async {
    final uni = dir('Uni');
    final algo = dir('Uni${Platform.pathSeparator}Algorithms');
    write(algo, 'heaps.pdf', 'h');
    write(uni, 'intro.pdf', 'i');
    await watcher.start();
    await watcher.addFolder(algo);
    await watcher.addFolder(uni);
    await settle();
    final courses = {
      for (final c in await db.select(db.courses).get()) c.name: c.id,
    };
    final byCourse = {for (final l in await lectures()) l.title: l.courseId};
    expect(byCourse, {
      'heaps.pdf': courses['Algorithms'],
      'intro.pdf': courses['Uni'],
    });
  });

  test('real file system events are picked up', () async {
    final real = FolderWatcherService(
      db,
      settleDelay: const Duration(milliseconds: 300),
      random: Random(3),
    );
    addTearDown(real.dispose);
    final algo = dir('Algorithms');
    await real.start();
    await real.addFolder(algo);
    await Future<void>.delayed(const Duration(seconds: 1));
    write(algo, 'live.pdf', 'live');
    for (var i = 0; i < 50 && (await lectures()).isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect((await lectures()).single.title, 'live.pdf');
  }, timeout: const Timeout(Duration(seconds: 30)));
}
