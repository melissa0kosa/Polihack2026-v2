import 'dart:async';

import '../models/note.dart';
import '../models/quiz.dart';
import 'worker_client.dart';
import 'worker_models.dart';

/// Where processed results go. The local database (#13) implements this.
abstract interface class ProcessedLectureSink {
  /// The lecture was uploaded and a job started (`status = queued`).
  Future<void> lectureQueued(String lectureId, String jobId);

  /// Job progress, for a progress indicator.
  Future<void> lectureProgress(String lectureId, WorkerJob job);

  /// Processing finished: store the worker's lecture fields and the results.
  Future<void> lectureReady({
    required WorkerLectureInfo lecture,
    required Note note,
    required List<Map<String, Object?>> flashcards,
    required List<QuizQuestion> quiz,
  });

  /// Processing failed; [error.code] is a contract error code (§3.6).
  Future<void> lectureFailed(String lectureId, WorkerException error);

  /// The worker found the same content in lecture [duplicateOf] and generated nothing
  /// (contracts §2.3): this lecture's files move to that one and this lecture goes away.
  Future<void> lectureDuplicate(String lectureId, String duplicateOf);
}

/// Uploads a lecture file, follows the job and hands the results to a sink.
///
/// Usage (folder watcher, #14):
/// ```dart
/// await processor.process(filePath: path, fileName: name, metadata: meta);
/// ```
class LectureProcessor {
  LectureProcessor({
    required this.client,
    required this.sink,
    this.pollInterval = const Duration(seconds: 3),
  });

  final WorkerClient client;
  final ProcessedLectureSink sink;
  final Duration pollInterval;

  /// Runs the whole flow. Never throws: failures end in
  /// [ProcessedLectureSink.lectureFailed]. Returns true when the lecture is
  /// ready.
  Future<bool> process({
    required String filePath,
    required String fileName,
    required UploadMetadata metadata,
  }) async {
    final lectureId = metadata.lectureId;
    try {
      final upload = await client.uploadLecture(
        filePath: filePath,
        fileName: fileName,
        metadata: metadata,
      );
      await sink.lectureQueued(lectureId, upload.jobId);
      return await resume(lectureId: lectureId, jobId: upload.jobId);
    } on WorkerException catch (e) {
      await sink.lectureFailed(lectureId, e);
      return false;
    } catch (_) {
      await sink.lectureFailed(lectureId, _unexpected);
      return false;
    }
  }

  /// Follows an already uploaded job, e.g. after the app was restarted while
  /// a lecture was still processing.
  Future<bool> resume({
    required String lectureId,
    required String jobId,
  }) async {
    try {
      WorkerJob? last;
      await for (final job in client.watchJob(jobId, interval: pollInterval)) {
        last = job;
        if (!job.isFinished) await sink.lectureProgress(lectureId, job);
      }
      if (last?.status == WorkerJobStatus.duplicate) {
        final original = last!.duplicateOf;
        if (original == null || original == lectureId) {
          await sink.lectureFailed(lectureId, _unexpected);
          return false;
        }
        await sink.lectureDuplicate(lectureId, original);
        return true;
      }
      if (last == null || last.status == WorkerJobStatus.failed) {
        await sink.lectureFailed(
          lectureId,
          last?.error ??
              const WorkerException('internal_error', 'Processing failed.'),
        );
        return false;
      }
      final (lecture: info, :note) = await client.getNotes(lectureId);
      final flashcards = await client.getFlashcards(lectureId);
      final quiz = await client.getQuiz(lectureId);
      await sink.lectureReady(
        lecture: info,
        note: note,
        flashcards: flashcards,
        quiz: quiz,
      );
      return true;
    } on WorkerException catch (e) {
      await sink.lectureFailed(lectureId, e);
      return false;
    } catch (_) {
      // Malformed results (a parse error) must not crash the folder watcher.
      await sink.lectureFailed(lectureId, _unexpected);
      return false;
    }
  }
}

const _unexpected = WorkerException(
  'invalid_response',
  'The worker sent results the app could not read.',
);
