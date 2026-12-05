import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/course.dart';
import '../data/course_resync.dart';

/// "Resync": look for new files of this course now (#143). Hidden when the
/// course has no source to check, or in demo mode.
class ResyncButton extends ConsumerStatefulWidget {
  const ResyncButton({super.key, required this.course});

  final Course course;

  @override
  ConsumerState<ResyncButton> createState() => _ResyncButtonState();
}

class _ResyncButtonState extends ConsumerState<ResyncButton> {
  bool _running = false;

  Future<void> _resync(CourseResync resync) async {
    setState(() => _running = true);
    final messenger = ScaffoldMessenger.of(context);
    String message;
    try {
      message = (await resync.resync(widget.course)).message;
    } catch (_) {
      message = 'Could not check for new files. Try again.';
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
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Tooltip(
        message: 'Look for new files in $from now',
        child: TextButton.icon(
          onPressed: _running ? null : () => _resync(resync),
          icon: _running
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync),
          label: Text(_running ? 'Checking…' : 'Resync'),
        ),
      ),
    );
  }
}
