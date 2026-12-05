import '../models/enum_parsing.dart';

/// Status of a worker job (contracts §3.3, `GET /v1/jobs/{job_id}`).
enum WorkerJobStatus { queued, processing, ready, failed, duplicate }

/// Processing stage of a worker job.
enum WorkerJobStage {
  queued,
  extracting,
  transcribing,
  generatingNotes,
  generatingCards,
  saving,
  done,
}

/// A failure reported by the worker (contracts §3.6), or by the client itself
/// for network problems (`code` = `network_error` / `timeout`).
class WorkerException implements Exception {
  const WorkerException(
    this.code,
    this.message, {
    this.statusCode,
    this.retryAt,
  });

  /// From a contract error object (§3.6): `{code, message, retry_at?}`.
  factory WorkerException.fromErrorJson(
    Map<Object?, Object?> error, {
    int? statusCode,
    String fallbackMessage = 'Processing failed.',
  }) => WorkerException(
    error['code'] is String ? error['code']! as String : 'internal_error',
    error['message'] is String ? error['message']! as String : fallbackMessage,
    statusCode: statusCode,
    retryAt: error['retry_at'] is String
        ? DateTime.tryParse(error['retry_at']! as String)
        : null,
  );

  /// Contract error code, e.g. `unsupported_file_type`, `generation_failed`.
  final String code;
  final String message;

  /// HTTP status, null for network errors and failed jobs.
  final int? statusCode;

  /// For `quota_exceeded`: when the worker expects the AI quota back (contracts §3.6, v5).
  final DateTime? retryAt;

  /// True for problems that may go away by trying again later.
  bool get isRetryable => switch (code) {
    'network_error' ||
    'timeout' ||
    'internal_error' ||
    'generation_failed' ||
    'transcription_failed' => true,
    _ => statusCode != null && statusCode! >= 500,
  };

  @override
  String toString() => 'WorkerException($code, $statusCode): $message';
}

/// Response of `POST /v1/lectures`.
class UploadResult {
  const UploadResult({required this.jobId, required this.lectureId});

  factory UploadResult.fromJson(Map<String, Object?> json) => UploadResult(
    jobId: json['job_id']! as String,
    lectureId: json['lecture_id']! as String,
  );

  final String jobId;
  final String lectureId;
}

/// Response of `GET /v1/jobs/{job_id}`.
class WorkerJob {
  const WorkerJob({
    required this.jobId,
    required this.lectureId,
    required this.status,
    required this.stage,
    required this.progress,
    this.error,
    this.duplicateOf,
  });

  factory WorkerJob.fromJson(Map<String, Object?> json) {
    final error = json['error'];
    return WorkerJob(
      jobId: json['job_id']! as String,
      lectureId: json['lecture_id']! as String,
      status: parseEnum(
        WorkerJobStatus.values,
        json['status'],
        WorkerJobStatus.processing,
      ),
      stage: _parseStage(json['stage']),
      progress: ((json['progress'] as num?) ?? 0).toDouble().clamp(0.0, 1.0),
      error: error is Map ? WorkerException.fromErrorJson(error) : null,
      duplicateOf: json['duplicate_of'] as String?,
    );
  }

  final String jobId;
  final String lectureId;
  final WorkerJobStatus status;
  final WorkerJobStage stage;

  /// 0.0–1.0, approximate.
  final double progress;

  /// Set when [status] is [WorkerJobStatus.failed].
  final WorkerException? error;

  /// Set when [status] is [WorkerJobStatus.duplicate]: the lecture with the same content
  /// (contracts §3.3). Nothing was generated for this one.
  final String? duplicateOf;

  bool get isFinished =>
      status == WorkerJobStatus.ready ||
      status == WorkerJobStatus.failed ||
      status == WorkerJobStatus.duplicate;
}

WorkerJobStage _parseStage(Object? value) => switch (value) {
  'queued' => WorkerJobStage.queued,
  'extracting' => WorkerJobStage.extracting,
  'transcribing' => WorkerJobStage.transcribing,
  'generating_notes' => WorkerJobStage.generatingNotes,
  'generating_cards' => WorkerJobStage.generatingCards,
  'saving' => WorkerJobStage.saving,
  'done' => WorkerJobStage.done,
  _ => WorkerJobStage.queued,
};

/// Lecture fields set by the worker (the `lecture` part of
/// `GET /v1/lectures/{id}/notes`). The app copies these into its Lecture.
class WorkerLectureInfo {
  const WorkerLectureInfo({
    required this.id,
    required this.outputLanguage,
    this.suggestedTitle,
    this.sourceLanguage,
    this.slideCount,
    this.durationSec,
    this.estimatedMinutes,
  });

  factory WorkerLectureInfo.fromJson(Map<String, Object?> json) =>
      WorkerLectureInfo(
        id: json['id']! as String,
        outputLanguage: json['output_language'] as String? ?? '',
        suggestedTitle: json['suggested_title'] as String?,
        sourceLanguage: json['source_language'] as String?,
        slideCount: (json['slide_count'] as num?)?.toInt(),
        durationSec: (json['duration_sec'] as num?)?.toDouble(),
        estimatedMinutes: (json['estimated_minutes'] as num?)?.toInt(),
      );

  final String id;
  final String outputLanguage;
  final String? suggestedTitle;
  final String? sourceLanguage;
  final int? slideCount;
  final double? durationSec;
  final int? estimatedMinutes;
}

/// What the app sends with an upload (`metadata` part of `POST /v1/lectures`).
class UploadMetadata {
  const UploadMetadata({
    required this.lectureId,
    required this.courseId,
    required this.title,
    required this.orderIndex,
    required this.outputLanguage,
    this.sourceLanguage = 'auto',
    this.compareLectureIds = const [],
  });

  /// At most this many `compare_lecture_ids` are sent (contracts §3.3).
  static const maxCompareLectureIds = 200;

  final String lectureId;
  final String courseId;
  final String title;
  final int orderIndex;
  final String outputLanguage;

  /// BCP-47 code, or `auto` to let the worker detect it.
  final String sourceLanguage;

  /// The course's other ready lectures: the worker checks the new file against them before
  /// any AI call and reports `duplicate` when it has the same content (#140).
  final List<String> compareLectureIds;

  Map<String, Object?> toJson() => {
    'lecture_id': lectureId,
    'course_id': courseId,
    'title': title,
    'order_index': orderIndex,
    'output_language': outputLanguage,
    'source_language': sourceLanguage,
    if (compareLectureIds.isNotEmpty)
      'compare_lecture_ids': compareLectureIds
          .take(maxCompareLectureIds)
          .toList(),
  };
}
