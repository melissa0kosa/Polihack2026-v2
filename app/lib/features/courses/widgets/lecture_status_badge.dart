import 'package:material_ui/material_ui.dart';

import '../../../core/models/lecture.dart';

/// User-facing text for a worker error code (contracts §3.6).
String lectureErrorText(String? code) => switch (code) {
  'unsupported_file_type' => 'This file type is not supported',
  'file_too_large' => 'The file is too large',
  'extraction_failed' => 'The file could not be read',
  'transcription_failed' => 'The recording could not be transcribed',
  'generation_failed' => 'Notes could not be generated',
  'unauthorized' => 'Sign in again to process this lecture',
  _ => 'Processing failed',
};

/// Status label for a lecture: icon (spinner while processing) plus text.
class LectureStatusBadge extends StatelessWidget {
  const LectureStatusBadge({super.key, required this.lecture});

  final Lecture lecture;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (Widget icon, String label, Color color) = switch (lecture.status) {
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
        scheme.primary,
      ),
      LectureStatus.ready => (
        const Icon(Icons.check_circle, size: 16),
        lecture.estimatedMinutes == null
            ? 'Ready'
            : 'Ready · ~${lecture.estimatedMinutes} min',
        scheme.primary,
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
