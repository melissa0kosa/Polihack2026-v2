import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/lecture.dart';
import '../../core/watcher/upload_queue.dart';
import '../chat/chat_feature.dart';
import '../flashcards/data/flashcards_providers.dart';
import 'data/courses_providers.dart';
import 'data/processing_status.dart';
import 'widgets/cloud_file_marker.dart';
import 'widgets/lecture_status_badge.dart';
import 'widgets/processing_pause_banner.dart';
import 'widgets/resync_button.dart';
import 'widgets/sign_in_notice.dart';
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

    final pause = ref.watch(lecturePauseProvider);
    final now = ref.watch(pauseClockProvider)();

    Future<void> retryLectures(Future<String> Function() action) async {
      final messenger = ScaffoldMessenger.of(context);
      String message;
      try {
        message = await action();
      } catch (_) {
        message = 'Could not retry. Try again.';
      }
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }

    final actions = ref.read(lectureActionsProvider);
    void retryOne(Lecture lecture) => retryLectures(
      () async => await actions.retry(lecture.id)
          ? 'Sent for processing again.'
          : 'This lecture is not failed anymore.',
    );
    void retryAll() => retryLectures(() async {
      final n = await actions.retryFailed(courseId);
      return switch (n) {
        0 => 'No failed lectures left.',
        1 => '1 lecture sent for processing again.',
        _ => '$n lectures sent for processing again.',
      };
    });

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
        child: Column(
          children: [
            const ProcessingPauseBanner(),
            SignInToProcessNotice(lectures: list),
            if (list.where((l) => l.status == LectureStatus.failed).length
                case final failed when failed > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$failed lectures could not be processed.',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: retryAll,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry all'),
                    ),
                  ],
                ),
              ),
            if (list.any((l) => l.status == LectureStatus.ready))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    onPressed: () => context.go(
                      '/courses/${Uri.encodeComponent(courseId)}/concept-map',
                    ),
                    icon: const Icon(Icons.account_tree_outlined),
                    label: const Text('Concept map'),
                  ),
                ),
              ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: list.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) => _LectureTile(
                  lecture: list[i],
                  pause: pause,
                  now: now,
                  onRetry: () => retryOne(list[i]),
                ),
              ),
            ),
          ],
        ),
      ),
      _ => const LoadingView(),
    };

    // Narrow windows: icons with tooltips, so the toolbar fits.
    final compact = MediaQuery.sizeOf(context).width < 900;
    Widget action(String label, Widget icon, String path) => compact
        ? IconButton(
            tooltip: label,
            onPressed: () => context.go(path),
            icon: icon,
          )
        : Padding(
            padding: const EdgeInsets.only(right: 4),
            child: TextButton.icon(
              onPressed: () => context.go(path),
              icon: icon,
              label: Text(label),
            ),
          );
    final coursePath = '/courses/${Uri.encodeComponent(courseId)}';
    final anyReady = switch (lectures) {
      AsyncData(value: final list) => list.any(
        (l) => l.status == LectureStatus.ready,
      ),
      _ => false,
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (course case AsyncData(value: final c?))
            ResyncButton(course: c, compact: compact),
          if (ref.watch(dueCardCountProvider(courseId))
              case AsyncData(value: final due) when due > 0)
            action(
              'Review cards',
              Badge.count(count: due, child: const Icon(Icons.layers_outlined)),
              '$coursePath/review',
            ),
          if (anyReady)
            action(
              'Course quiz',
              const Icon(Icons.checklist_rounded),
              '$coursePath/quiz',
            ),
          // Always offered: the chat says when there is nothing to ask yet.
          if (chatEnabled)
            action(
              'Ask about this course',
              const Icon(Icons.chat_bubble_outline_rounded),
              '$coursePath/chat',
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: body,
    );
  }
}

class _LectureTile extends StatelessWidget {
  const _LectureTile({
    required this.lecture,
    required this.pause,
    required this.now,
    required this.onRetry,
  });

  final Lecture lecture;
  final QueuePause? pause;
  final DateTime now;
  final VoidCallback onRetry;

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
        child: Row(
          children: [
            Flexible(
              child: LectureStatusBadge(
                lecture: lecture,
                pause: pause,
                now: now,
              ),
            ),
            const SizedBox(width: 10),
            CloudFileMarker(sourceFileId: lecture.sourceFileId),
          ],
        ),
      ),
      trailing: lecture.status == LectureStatus.failed
          ? TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            )
          : const Icon(Icons.chevron_right),
      onTap: () => context.go(
        '/courses/${Uri.encodeComponent(lecture.courseId)}'
        '/lectures/${Uri.encodeComponent(lecture.id)}',
      ),
    );
  }
}
