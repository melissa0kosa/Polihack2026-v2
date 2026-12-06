import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/course.dart';
import '../data/course_resync.dart';

/// "Resync": look for new or changed files of a course, or of one lecture
/// when [lectureId] is set, now (#143). Hidden when the course has no source
/// to check, or in demo mode.
class ResyncButton extends ConsumerStatefulWidget {
  const ResyncButton({
    super.key,
    required this.course,
    this.lectureId,
    this.compact = false,
  });

  final Course course;
  final String? lectureId;

  /// Icon only (narrow windows); the label moves to the tooltip.
  final bool compact;

  @override
  ConsumerState<ResyncButton> createState() => _ResyncButtonState();
}

class _ResyncButtonState extends ConsumerState<ResyncButton> {
  bool _running = false;

  Future<void> _resync(CourseResync resync) async {
    setState(() => _running = true);
    final messenger = ScaffoldMessenger.of(context);
    final lectureId = widget.lectureId;
    String message;
    try {
      final result = lectureId == null
          ? await resync.resyncCourse(widget.course.id)
          : await resync.resyncLecture(lectureId);
      message = resyncMessage(result, lecture: lectureId != null);
    } catch (_) {
      // The service never throws; this is only a safety net.
      message = 'Could not resync. Try again.';
    }
    if (mounted) setState(() => _running = false);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final resync = ref.watch(courseResyncProvider);
    if (resync == null || !resync.canResync(widget.course)) {
      return const SizedBox.shrink();
    }
    final from = widget.course.source == CourseSource.moodle
        ? 'Moodle'
        : 'the course folder';
    final what = widget.lectureId == null
        ? 'Look for new files in $from now'
        : "Read this lecture's file again from $from";
    final icon = _running
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.cloud_sync_outlined);
    if (widget.compact) {
      return IconButton(
        tooltip: _running ? 'Checking…' : 'Resync: $what',
        onPressed: _running ? null : () => _resync(resync),
        icon: icon,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Tooltip(
        message: what,
        child: TextButton.icon(
          onPressed: _running ? null : () => _resync(resync),
          icon: icon,
          label: Text(_running ? 'Checking…' : 'Resync'),
        ),
      ),
    );
  }
}
