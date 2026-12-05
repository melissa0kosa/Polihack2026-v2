import 'enum_parsing.dart';

/// Processing state of a lecture (contracts §2.3).
enum LectureStatus { pending, queued, processing, ready, failed }

/// A lecture (contracts §2.3, with the nullable fields agreed in #27).
class Lecture {
  const Lecture({
    required this.id,
    required this.courseId,
    required this.sourceFileId,
    required this.title,
    required this.orderIndex,
    required this.status,
    required this.outputLanguage,
    this.jobId,
    this.errorCode,
    this.sourceLanguage,
    this.slideCount,
    this.durationSec,
    this.estimatedMinutes,
    this.processedAt,
    this.suggestedTitle,
  });

  factory Lecture.fromJson(Map<String, Object?> json) => Lecture(
    id: json['id']! as String,
    courseId: json['course_id']! as String,
    sourceFileId: json['source_file_id']! as String,
    title: json['title']! as String,
    orderIndex: (json['order_index']! as num).toInt(),
    // Unknown status: treat as not uploaded yet, the safest default.
    status: parseEnum(
      LectureStatus.values,
      json['status'],
      LectureStatus.pending,
    ),
    outputLanguage: json['output_language']! as String,
    jobId: json['job_id'] as String?,
    errorCode: json['error_code'] as String?,
    sourceLanguage: json['source_language'] as String?,
    slideCount: (json['slide_count'] as num?)?.toInt(),
    durationSec: (json['duration_sec'] as num?)?.toDouble(),
    estimatedMinutes: (json['estimated_minutes'] as num?)?.toInt(),
    processedAt: json['processed_at'] == null
        ? null
        : DateTime.parse(json['processed_at']! as String),
    suggestedTitle: json['suggested_title'] as String?,
  );

  final String id;
  final String courseId;
  final String sourceFileId;
  final String title;

  /// 0-based position within the course.
  final int orderIndex;
  final LectureStatus status;
  final String outputLanguage;
  final String? jobId;

  /// Contract error code (§3.6) when [status] is failed.
  final String? errorCode;
  final String? sourceLanguage;
  final int? slideCount;
  final double? durationSec;

  /// Null until the worker sets it.
  final int? estimatedMinutes;
  final DateTime? processedAt;
  final String? suggestedTitle;

  Lecture copyWith({
    LectureStatus? status,
    String? errorCode,
    int? estimatedMinutes,
    DateTime? processedAt,
  }) => Lecture(
    id: id,
    courseId: courseId,
    sourceFileId: sourceFileId,
    title: title,
    orderIndex: orderIndex,
    status: status ?? this.status,
    outputLanguage: outputLanguage,
    jobId: jobId,
    errorCode: errorCode ?? this.errorCode,
    sourceLanguage: sourceLanguage,
    slideCount: slideCount,
    durationSec: durationSec,
    estimatedMinutes: estimatedMinutes ?? this.estimatedMinutes,
    processedAt: processedAt ?? this.processedAt,
    suggestedTitle: suggestedTitle,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'course_id': courseId,
    'source_file_id': sourceFileId,
    'title': title,
    'order_index': orderIndex,
    'status': status.name,
    'output_language': outputLanguage,
    'job_id': jobId,
    'error_code': errorCode,
    'source_language': sourceLanguage,
    'slide_count': slideCount,
    'duration_sec': durationSec,
    'estimated_minutes': estimatedMinutes,
    'processed_at': processedAt?.toUtc().toIso8601String(),
    'suggested_title': suggestedTitle,
  };
}
