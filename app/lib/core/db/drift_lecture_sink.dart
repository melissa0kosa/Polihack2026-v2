import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/note.dart';
import '../models/quiz.dart';
import '../worker_client/lecture_processor.dart';
import '../worker_client/worker_models.dart';
import 'database.dart';

/// Stores what the worker returns (#22) in the local database, so results show up right after
/// processing without waiting for sync (contracts §3.3).
///
/// Worker-owned data (lecture processing columns, notes, flashcards, quiz questions) is written
/// clean: the worker already saved it to Supabase, and sync never pushes it. Only the app's own
/// change, a lecture going to `queued`, is marked dirty.
class DriftLectureSink implements ProcessedLectureSink {
  DriftLectureSink(this._db, {DateTime Function()? clock})
    : _clock = clock ?? (() => DateTime.now().toUtc());

  final AppDatabase _db;
  final DateTime Function() _clock;

  $LecturesTable get _lectures => _db.lectures;

  @override
  Future<void> lectureQueued(String lectureId, String jobId) =>
      (_db.update(_lectures)..where((l) => l.id.equals(lectureId))).write(
        LecturesCompanion(
          status: const Value('queued'),
          jobId: Value(jobId),
          errorCode: const Value(null),
          updatedAt: Value(_clock()),
          dirty: const Value(true),
        ),
      );

  @override
  Future<void> lectureProgress(String lectureId, WorkerJob job) async {
    if (job.status != WorkerJobStatus.processing) return;
    // Only moves forward: a late progress event must not turn a ready lecture back.
    await (_db.update(_lectures)..where(
          (l) => l.id.equals(lectureId) & l.status.isIn(['pending', 'queued']),
        ))
        .write(const LecturesCompanion(status: Value('processing')));
  }

  @override
  Future<void> lectureFailed(String lectureId, WorkerException error) =>
      (_db.update(_lectures)..where((l) => l.id.equals(lectureId))).write(
        LecturesCompanion(
          status: const Value('failed'),
          errorCode: Value(error.code),
        ),
      );

  @override
  Future<void> lectureDuplicate(String lectureId, String duplicateOf) {
    final now = _clock();
    // One write, pushed together (contracts §2.3): the files move to the original lecture and
    // this one is soft-deleted, so no device ever sees a live `duplicate` lecture.
    return _db.transaction(() async {
      await (_db.update(
            _db.sourceFiles,
          )..where((s) => s.lectureId.equals(lectureId) & s.deletedAt.isNull()))
          .write(
            SourceFilesCompanion(
              lectureId: Value(duplicateOf),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
      await (_db.update(_lectures)..where((l) => l.id.equals(lectureId))).write(
        LecturesCompanion(
          status: const Value('duplicate'),
          duplicateOf: Value(duplicateOf),
          errorCode: const Value(null),
          deletedAt: Value(now),
          updatedAt: Value(now),
          dirty: const Value(true),
        ),
      );
    });
  }

  @override
  Future<void> lectureReady({
    required WorkerLectureInfo lecture,
    required Note note,
    required List<Map<String, Object?>> flashcards,
    required List<QuizQuestion> quiz,
  }) async {
    final now = _clock();
    await _db.transaction(() async {
      await (_db.update(
        _lectures,
      )..where((l) => l.id.equals(lecture.id))).write(
        LecturesCompanion(
          status: const Value('ready'),
          errorCode: const Value(null),
          suggestedTitle: Value(lecture.suggestedTitle),
          sourceLanguage: Value(lecture.sourceLanguage),
          slideCount: Value(lecture.slideCount),
          durationSec: Value(lecture.durationSec),
          estimatedMinutes: Value(lecture.estimatedMinutes),
          processedAt: Value(now),
        ),
      );

      // Note: one live note per lecture and language; an older one is soft-deleted.
      await _db
          .into(_db.notes)
          .insertOnConflictUpdate(
            NotesCompanion.insert(
              id: note.id,
              lectureId: lecture.id,
              language: note.language,
              content: jsonEncode(note.content.toJson()),
              verified: Value(note.verified),
              model: note.model,
              generatedAt: note.generatedAt.toUtc(),
              updatedAt: Value(now),
              deletedAt: const Value(null),
            ),
          );
      await (_db.update(_db.notes)..where(
            (n) =>
                n.lectureId.equals(lecture.id) &
                n.language.equals(note.language) &
                n.id.equals(note.id).not() &
                n.deletedAt.isNull(),
          ))
          .write(NotesCompanion(deletedAt: Value(now)));

      // Flashcards and questions: re-processing replaces the old ones, which are soft-deleted
      // so card_states / review_logs keep valid references (contracts §3.3).
      final cardIds = <String>[];
      for (final card in flashcards) {
        final id = card['id'];
        if (id is! String) continue;
        cardIds.add(id);
        await _db
            .into(_db.flashcards)
            .insertOnConflictUpdate(
              FlashcardsCompanion.insert(
                id: id,
                lectureId: lecture.id,
                courseId: card['course_id'] as String? ?? '',
                front: card['front'] as String? ?? '',
                back: card['back'] as String? ?? '',
                conceptId: Value(card['concept_id'] as String?),
                bloomLevel: card['bloom_level'] as String? ?? 'remember',
                citations: Value(jsonEncode(card['citations'] ?? const [])),
                updatedAt: Value(now),
                deletedAt: const Value(null),
              ),
            );
      }
      await (_db.update(_db.flashcards)..where(
            (f) =>
                f.lectureId.equals(lecture.id) &
                f.id.isNotIn(cardIds) &
                f.deletedAt.isNull(),
          ))
          .write(FlashcardsCompanion(deletedAt: Value(now)));

      for (final q in quiz) {
        final json = q.toJson();
        await _db
            .into(_db.quizQuestions)
            .insertOnConflictUpdate(
              QuizQuestionsCompanion.insert(
                id: q.id,
                lectureId: lecture.id,
                courseId: q.courseId,
                question: q.question,
                options: jsonEncode(json['options']),
                correctOptionId: q.correctOptionId,
                explanation: q.explanation,
                topic: q.topic,
                conceptId: Value(q.conceptId),
                bloomLevel: q.bloomLevel.name,
                difficulty: q.difficulty.name,
                citations: Value(jsonEncode(json['citations'])),
                updatedAt: Value(now),
                deletedAt: const Value(null),
              ),
            );
      }
      await (_db.update(_db.quizQuestions)..where(
            (q) =>
                q.lectureId.equals(lecture.id) &
                q.id.isNotIn([for (final q in quiz) q.id]) &
                q.deletedAt.isNull(),
          ))
          .write(QuizQuestionsCompanion(deletedAt: Value(now)));
    });
  }
}

/// Where the lecture processor (folder watcher, #14) stores results.
final processedLectureSinkProvider = Provider<ProcessedLectureSink>(
  (ref) => DriftLectureSink(ref.watch(appDatabaseProvider)),
);
