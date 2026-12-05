import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/course.dart';
import '../../../core/models/lecture.dart';
import '../../../core/watcher/processing_selection.dart';

/// A Moodle course whose lectures wait for the student to choose it (#90,
/// #291): it says so and offers **Process**. Choosing starts the upload queue
/// at once. Nothing shown for chosen courses, other sources, or while the
/// choice is unknown.
class ProcessCourseButton extends ConsumerWidget {
  const ProcessCourseButton({
    super.key,
    required this.course,
    required this.lectures,
  });

  final Course course;
  final List<Lecture>? lectures;

  /// Whether [course] waits to be chosen, given the chosen ids.
  static bool waits(
    Course course,
    List<Lecture>? lectures,
    Set<String> chosen,
  ) =>
      course.source == CourseSource.moodle &&
      !chosen.contains(course.id) &&
      (lectures?.any((l) => l.status == LectureStatus.pending) ?? false);

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(processingSelectionProvider)
          .setChosen(course.id, chosen: true);
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Could not start. Try again.')),
        );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chosen = ref.watch(chosenCoursesProvider).value;
    if (chosen == null || !waits(course, lectures, chosen)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: FilledButton.tonalIcon(
        // Moodle lectures aren't processed until the course is chosen.
        onPressed: () => _choose(context, ref),
        icon: const Icon(Icons.play_arrow_rounded),
        label: const Text('Process'),
      ),
    );
  }
}
