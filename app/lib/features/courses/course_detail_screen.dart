import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/lecture.dart';
import '../chat/chat_feature.dart';
import '../flashcards/data/flashcards_providers.dart';
import 'data/courses_providers.dart';
import 'widgets/lecture_status_badge.dart';
import 'widgets/state_views.dart';

/// One course with its lectures and their processing status.
class CourseDetailScreen extends ConsumerWidget {
  const CourseDetailScreen({super.key, required this.courseId});

  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final course = ref.watch(courseProvider(courseId));
    final lectures = ref.watch(lecturesProvider(courseId));

    void retry() {
      ref.invalidate(courseProvider(courseId));
      ref.invalidate(lecturesProvider(courseId));
    }

    final title = switch (course) {
      AsyncData(value: final c?) => c.name,
      _ => 'Course',
    };

    final Widget body = switch ((course, lectures)) {
      (AsyncError(), _) ||
      (_, AsyncError()) => ErrorView(what: 'this course', onRetry: retry),
      (AsyncData(value: null), _) => MessageView(
        icon: Icons.search_off,
        title: 'Course not found',
        message: 'It may have been deleted.',
        actionLabel: 'Back to Courses',
        onAction: () => context.go('/courses'),
      ),
      (AsyncData(), AsyncData(value: final list)) when list.isEmpty =>
        const MessageView(
          icon: Icons.description_outlined,
          title: 'No lectures yet',
          message:
              'Lectures appear here when files are added to this course '
              'folder or found on Moodle.',
        ),
      (AsyncData(), AsyncData(value: final list)) => MaxWidth(
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: list.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, i) => _LectureTile(lecture: list[i]),
        ),
      ),
      _ => const LoadingView(),
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (ref.watch(dueCardCountProvider(courseId))
              case AsyncData(value: final due) when due > 0)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: TextButton.icon(
                onPressed: () => context.go(
                  '/courses/${Uri.encodeComponent(courseId)}/review',
                ),
                icon: Badge.count(count: due, child: const Icon(Icons.style)),
                label: const Text('Review cards'),
              ),
            ),
          if (lectures case AsyncData(value: final list)
              when list.any((l) => l.status == LectureStatus.ready))
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton.icon(
                onPressed: () => context.go(
                  '/courses/${Uri.encodeComponent(courseId)}/quiz',
                ),
                icon: const Icon(Icons.quiz_outlined),
                label: const Text('Course quiz'),
              ),
            ),
          if (lectures case AsyncData(value: final list)
              when chatEnabled &&
                  list.any((l) => l.status == LectureStatus.ready))
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton.icon(
                onPressed: () => context.go(
                  '/courses/${Uri.encodeComponent(courseId)}/chat',
                ),
                icon: const Icon(Icons.forum_outlined),
                label: const Text('Ask'),
              ),
            ),
        ],
      ),
      body: body,
    );
  }
}

class _LectureTile extends StatelessWidget {
  const _LectureTile({required this.lecture});

  final Lecture lecture;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      key: ValueKey(lecture.id),
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.secondaryContainer,
        foregroundColor: theme.colorScheme.onSecondaryContainer,
        child: Text('${lecture.orderIndex + 1}'),
      ),
      title: Text(lecture.title),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: LectureStatusBadge(lecture: lecture),
        ),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.go(
        '/courses/${Uri.encodeComponent(lecture.courseId)}'
        '/lectures/${Uri.encodeComponent(lecture.id)}',
      ),
    );
  }
}
