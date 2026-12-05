import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';

import '../../../core/db/database.dart';
import '../../../core/models/course.dart';
import '../../../core/models/flashcard.dart';
import '../../../core/models/lecture.dart';
import '../../../core/models/note.dart';
import '../../../core/models/quiz.dart';
import '../../../core/worker_client/lecture_processor.dart';
import '../../../core/worker_client/worker_models.dart';
import '../../notes/data/slide_image_loader.dart';

/// One processed lecture of the pack: the worker API responses.
class DemoPackLecture {
  const DemoPackLecture({
    required this.lecture,
    required this.info,
    required this.note,
    required this.flashcards,
    required this.quiz,
  });

  final Lecture lecture;
  final WorkerLectureInfo info;
  final Note note;

  /// `GET /v1/lectures/{id}/flashcards` items, as stored by the sink.
  final List<Map<String, Object?>> flashcards;
  final List<QuizQuestion> quiz;
}

/// The demo pack (`demo/pack/`, see `docs/demo.md` §1): what the real
/// pipeline produced for the demo lectures, shown offline in demo mode (#121).
class DemoPack {
  DemoPack({
    required this.directory,
    required this.courses,
    required this.lectures,
  });

  final Directory directory;
  final List<Course> courses;
  final List<DemoPackLecture> lectures;

  static const _manifest = 'manifest.json';

  /// The pack folder: [override] when given, otherwise `demo/pack` in one of
  /// [from] or its parents (the repo root seen from `app/` or the build
  /// output). Null when there is none.
  static Directory? locate({String override = '', List<Directory>? from}) {
    bool hasManifest(Directory d) =>
        File('${d.path}${Platform.pathSeparator}$_manifest').existsSync();
    if (override.isNotEmpty) {
      final dir = Directory(override);
      return hasManifest(dir) ? dir : null;
    }
    final starts =
        from ?? [Directory.current, File(Platform.resolvedExecutable).parent];
    for (final start in starts) {
      Directory? dir = start.absolute;
      for (var i = 0; i < 10 && dir != null; i++) {
        final pack = Directory(
          [dir.path, 'demo', 'pack'].join(Platform.pathSeparator),
        );
        if (hasManifest(pack)) return pack;
        final parent = dir.parent;
        dir = parent.path == dir.path ? null : parent;
      }
    }
    return null;
  }

  /// Reads the pack. A lecture whose files are missing or broken is left
  /// out (and logged), so one bad lecture never hides the rest.
  static DemoPack read(Directory directory) {
    Object? json(List<String> parts) => jsonDecode(
      File([directory.path, ...parts].join(Platform.pathSeparator))
          .readAsStringSync(),
    );
    Map<String, Object?> object(Object? value) =>
        value is Map<String, Object?> ? value : const {};
    List<Map<String, Object?>> objects(Object? value) => [
      if (value is List)
        for (final item in value)
          if (item is Map<String, Object?>) item,
    ];

    final manifest = object(json([_manifest]));
    final courses = [
      for (final c in objects(manifest['courses'])) Course.fromJson(c),
    ];
    final lectures = <DemoPackLecture>[];
    for (final raw in objects(manifest['lectures'])) {
      try {
        final lecture = Lecture.fromJson(raw);
        if (!_safeId.hasMatch(lecture.id)) throw FormatException(lecture.id);
        final dir = ['lectures', lecture.id];
        final notes = object(json([...dir, 'notes.json']));
        lectures.add(
          DemoPackLecture(
            lecture: lecture,
            info: WorkerLectureInfo.fromJson({
              ...raw,
              ...object(notes['lecture']),
            }),
            note: Note.fromJson(object(notes['note'])),
            flashcards: objects(
              object(json([...dir, 'flashcards.json']))['flashcards'],
            ),
            quiz: [
              for (final q in objects(
                object(json([...dir, 'quiz.json']))['questions'],
              ))
                QuizQuestion.fromJson(q),
            ],
          ),
        );
      } catch (e) {
        debugPrint('Demo pack: skipping lecture ${raw['id']}: $e');
      }
    }
    return DemoPack(directory: directory, courses: courses, lectures: lectures);
  }

  /// Lecture ids name folders: only plain ids (UUIDs) are used as paths.
  static final _safeId = RegExp(r'^[A-Za-z0-9-]+$');

  /// Every flashcard of the pack.
  List<Flashcard> get flashcards => [
    for (final l in lectures) ...Flashcard.listFromJson(l.flashcards),
  ];

  /// Puts the pack into [db]: courses and lectures as rows, then each
  /// lecture's results through [sink], the same way the upload queue stores
  /// what the worker returns.
  Future<void> loadInto(AppDatabase db, ProcessedLectureSink sink) async {
    await db.transaction(() async {
      for (final c in courses) {
        await db
            .into(db.courses)
            .insertOnConflictUpdate(
              CoursesCompanion.insert(
                id: c.id,
                name: c.name,
                code: Value(c.code),
                source: c.source.name,
                color: Value(c.color),
              ),
            );
      }
      for (final l in lectures) {
        final lecture = l.lecture;
        await db
            .into(db.lectures)
            .insertOnConflictUpdate(
              LecturesCompanion.insert(
                id: lecture.id,
                courseId: lecture.courseId,
                sourceFileId: lecture.sourceFileId,
                title: lecture.title,
                orderIndex: Value(lecture.orderIndex),
                outputLanguage: lecture.outputLanguage,
              ),
            );
      }
    });
    for (final l in lectures) {
      await sink.lectureReady(
        lecture: l.info,
        note: l.note,
        flashcards: l.flashcards,
        quiz: l.quiz,
      );
    }
  }
}

/// Slide previews from `lectures/<id>/slides/<n>.png` of the pack.
class DemoPackSlideImageLoader implements SlideImageLoader {
  const DemoPackSlideImageLoader(this.directory);

  final Directory directory;

  @override
  Future<Uint8List?> load(String lectureId, int slide) async {
    if (!DemoPack._safeId.hasMatch(lectureId) || slide < 1) return null;
    final file = File(
      [
        directory.path,
        'lectures',
        lectureId,
        'slides',
        '$slide.png',
      ].join(Platform.pathSeparator),
    );
    try {
      return await file.readAsBytes();
    } on FileSystemException {
      return null;
    }
  }
}
