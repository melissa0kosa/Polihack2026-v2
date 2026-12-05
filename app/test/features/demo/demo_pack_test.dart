import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/drift_lecture_sink.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/features/demo/data/demo_pack.dart';

/// The repo's real pack, seen from `app/` where the tests run.
Directory realPack() => DemoPack.locate()!;

void main() {
  group('the real demo pack', () {
    test('is found from the app folder and parses completely', () {
      final pack = DemoPack.read(realPack());
      expect(pack.courses.map((c) => c.name), [
        'Algorithms and Data Structures',
        'Linear Algebra',
        'Operating Systems',
      ]);
      expect(
        pack.courses.singleWhere((c) => c.name == 'Linear Algebra').source,
        CourseSource.moodle,
      );
      // Every lecture of the manifest made it (none skipped as broken).
      expect(pack.lectures, hasLength(3));
      for (final l in pack.lectures) {
        expect(l.note.lectureId, l.lecture.id);
        expect(l.flashcards, isNotEmpty, reason: l.lecture.title);
        expect(l.quiz, isNotEmpty, reason: l.lecture.title);
        expect(l.info.estimatedMinutes, isNotNull);
      }
      expect(
        pack.flashcards,
        hasLength(
          pack.lectures.fold<int>(0, (n, l) => n + l.flashcards.length),
        ),
      );
    });

    test('loads into the database as ready lectures with results', () async {
      final db = AppDatabase(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );
      addTearDown(db.close);
      final pack = DemoPack.read(realPack());

      Future<void> load() => pack.loadInto(db, DriftLectureSink(db));
      await load();
      // Loading twice (a hot restart) changes nothing.
      await load();

      expect(await db.select(db.courses).get(), hasLength(3));
      final lectures = await db.select(db.lectures).get();
      expect(lectures.map((l) => l.status).toSet(), {'ready'});
      expect(lectures.every((l) => l.estimatedMinutes != null), isTrue);
      final notes = await (db.select(
        db.notes,
      )..where((n) => n.deletedAt.isNull())).get();
      expect(notes, hasLength(3));
      final cards = await (db.select(
        db.flashcards,
      )..where((f) => f.deletedAt.isNull())).get();
      expect(cards, hasLength(pack.flashcards.length));
      final questions = await (db.select(
        db.quizQuestions,
      )..where((q) => q.deletedAt.isNull())).get();
      expect(
        questions,
        hasLength(pack.lectures.fold<int>(0, (n, l) => n + l.quiz.length)),
      );
    });

    test('slide images come from the pack', () async {
      final dir = realPack();
      final heaps = DemoPack.read(dir).lectures.firstWhere(
        (l) =>
            (l.lecture.slideCount ?? 0) > 0 &&
            Directory(
              [
                dir.path,
                'lectures',
                l.lecture.id,
                'slides',
              ].join(Platform.pathSeparator),
            ).existsSync(),
      );
      final loader = DemoPackSlideImageLoader(dir);
      final png = await loader.load(heaps.lecture.id, 1);
      expect(png, isNotNull);
      expect(png!.sublist(1, 4), 'PNG'.codeUnits);
      expect(await loader.load(heaps.lecture.id, 999), isNull);
      expect(await loader.load(heaps.lecture.id, 0), isNull);
      expect(await loader.load(r'..\..\secret', 1), isNull);
    });
  });

  group('a broken pack', () {
    late Directory root;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('demo_pack_test');
    });
    tearDown(() => root.delete(recursive: true));

    void write(String path, String text) {
      final file = File(
        [root.path, ...path.split('/')].join(Platform.pathSeparator),
      );
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(text);
    }

    test('missing lecture files skip only that lecture', () {
      final good = File(
        [realPack().path, 'manifest.json'].join(Platform.pathSeparator),
      ).readAsStringSync();
      write('demo/pack/manifest.json', good);
      // Only the manifest: every lecture's files are missing.
      final pack = DemoPack.read(DemoPack.locate(from: [root])!);
      expect(pack.courses, hasLength(3));
      expect(pack.lectures, isEmpty);
    });

    test('no pack, or a wrong DEMO_PACK folder, is not found', () {
      expect(DemoPack.locate(from: [root]), isNull);
      expect(DemoPack.locate(override: root.path), isNull);
    });

    test('a lecture id that is not a plain id is never used as a path', () {
      write(
        'demo/pack/manifest.json',
        '{"courses": [], "lectures": [{"id": "../../x", "course_id": "c", '
            '"source_file_id": "f", "title": "t", "status": "ready", '
            '"output_language": "en"}]}',
      );
      final pack = DemoPack.read(DemoPack.locate(from: [root])!);
      expect(pack.lectures, isEmpty);
    });
  });
}
