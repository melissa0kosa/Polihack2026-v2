import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/models/lecture.dart';
import '../../../core/watcher/upload_queue.dart';
import '../data/processing_status.dart';

/// User-facing text for a worker error code (contracts §3.6).
String lectureErrorText(String? code) => switch (code) {
  'unsupported_file_type' => 'This file type is not supported',
  'file_too_large' => 'The file is too large',
  'extraction_failed' => 'The file could not be read',
  'transcription_failed' => 'The recording could not be transcribed',
  'generation_failed' => 'Notes could not be generated',
  'unauthorized' => 'Sign in again to process this lecture',
  'quota_exceeded' => 'The AI limit was reached',
  _ => 'Processing failed',
};

/// Status label for a lecture: icon (spinner while processing) plus text.
/// While processing is paused for the AI limit (#127), lectures still
/// waiting say so.
class LectureStatusBadge extends StatelessWidget {
  const LectureStatusBadge({
    super.key,
    required this.lecture,
    this.pause,
    this.now,
  });

  final Lecture lecture;

  /// The AI-limit pause, if any, and the time to show it against.
  final QueuePause? pause;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Amber while working, teal when ready; always with an icon and label.
    final palette = AppPalette.of(context);
    final pause = this.pause;
    final waiting =
        pause != null &&
        (lecture.status == LectureStatus.pending ||
            lecture.status == LectureStatus.queued);
    final (Widget icon, String label, Color color) = switch (lecture.status) {
      _ when waiting => (
        const Icon(Icons.hourglass_bottom, size: 16),
        pauseBadge(pause, now ?? DateTime.now()),
        scheme.tertiary,
      ),
      LectureStatus.pending => (
        const Icon(Icons.cloud_upload_outlined, size: 16),
        'Not uploaded yet',
        scheme.outline,
      ),
      LectureStatus.queued => (
        const Icon(Icons.hourglass_empty, size: 16),
        'Queued',
        scheme.outline,
      ),
      LectureStatus.processing => (
        const SizedBox.square(
          dimension: 14,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        'Processing',
        palette.spark,
      ),
      LectureStatus.ready => (
        const Icon(Icons.check_circle, size: 16),
        lecture.estimatedMinutes == null
            ? 'Ready'
            : 'Ready · ~${lecture.estimatedMinutes} min',
        palette.done,
      ),
      LectureStatus.failed => (
        const Icon(Icons.error, size: 16),
        'Failed: ${lectureErrorText(lecture.errorCode)}',
        scheme.error,
      ),
    };

    return Semantics(
      label: label,
      child: IconTheme.merge(
        data: IconThemeData(color: color),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: color),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
