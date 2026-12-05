import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/task_time_tracker.dart';
import '../study_plan/widgets/study_time_scope.dart';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/lecture.dart';
import '../chat/chat_feature.dart';
import '../courses/data/courses_providers.dart';
import '../courses/data/processing_status.dart';
import '../courses/widgets/cloud_file_marker.dart';
import '../courses/widgets/lecture_status_badge.dart';
import '../courses/widgets/resync_button.dart';
import '../courses/widgets/state_views.dart';
import 'data/notes_providers.dart';
import 'widgets/note_view.dart';

/// Generated notes for one lecture, with links to the source.
class LectureNotesScreen extends ConsumerWidget {
  const LectureNotesScreen({
    super.key,
    required this.courseId,
    required this.lectureId,
  });

  final String courseId;
  final String lectureId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = (courseId: courseId, lectureId: lectureId);
    final lecture = ref.watch(lectureProvider(ids));
    final note = ref.watch(noteProvider(lectureId));

    void retry() {
      ref.invalidate(lectureProvider(ids));
      ref.invalidate(noteProvider(lectureId));
    }

    final title = switch (lecture) {
      AsyncData(value: final l?) => l.suggestedTitle ?? l.title,
      _ => 'Lecture',
    };

    final Widget body = switch ((lecture, note)) {
      (AsyncError(), _) ||
      (_, AsyncError()) => ErrorView(what: 'the notes', onRetry: retry),
      (AsyncData(value: null), _) => MessageView(
        icon: Icons.search_off,
        title: 'Lecture not found',
        message: 'It may have been deleted.',
        actionLabel: 'Back to the course',
        onAction: () => context.go('/courses/${Uri.encodeComponent(courseId)}'),
      ),
      (AsyncData(value: final l?), _) when l.status != LectureStatus.ready =>
        _NotReady(lecture: l),
      (AsyncData(), AsyncData(value: final n))
          when n == null || n.content.isEmpty =>
        const MessageView(
          icon: Icons.sync,
          title: 'Notes are not here yet',
          message: 'They’re ready but haven’t synced to this device yet.',
        ),
      (AsyncData(value: final l?), AsyncData(value: final n?)) =>
        StudyTimeScope(
          activity: StudyActivity.notes,
          courseId: courseId,
          lectureId: lectureId,
          child: NoteView(
            note: n,
            header: _LectureHeader(lecture: l),
          ),
        ),
      _ => const LoadingView(),
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if ((ref.watch(courseProvider(courseId)), lecture) case (
            AsyncData(value: final c?),
            AsyncData(value: final l?),
          ))
            ResyncButton(course: c, lectureId: l.id),
          if (lecture case AsyncData(value: final l?))
            OpenLectureFileButton(lectureId: l.id),
          if (lecture case AsyncData(value: final l?)
              when l.status == LectureStatus.ready)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton.icon(
                onPressed: () => context.push(
                  '/courses/${Uri.encodeComponent(courseId)}'
                  '/lectures/${Uri.encodeComponent(lectureId)}/quiz',
                ),
                icon: const Icon(Icons.quiz_outlined),
                label: const Text('Quiz'),
              ),
            ),
          if (lecture case AsyncData(value: final l?)
              when chatEnabled && l.status == LectureStatus.ready)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton.icon(
                onPressed: () => context.push(
                  '/courses/${Uri.encodeComponent(courseId)}/chat'
                  '?lecture=${Uri.encodeComponent(lectureId)}',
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

class _NotReady extends ConsumerStatefulWidget {
  const _NotReady({required this.lecture});

  final Lecture lecture;

  @override
  ConsumerState<_NotReady> createState() => _NotReadyState();
}

class _NotReadyState extends ConsumerState<_NotReady> {
  bool _retrying = false;

  @override
  void initState() {
    super.initState();
    // The student wants this one: process it first (#117, #127).
    if (widget.lecture.status != LectureStatus.failed) {
      ref.read(lectureActionsProvider).prioritize(widget.lecture.id);
    }
  }

  Future<void> _retry() async {
    setState(() => _retrying = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final actions = ref.read(lectureActionsProvider);
      if (await actions.retry(widget.lecture.id)) {
        actions.prioritize(widget.lecture.id);
      }
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not retry. Try again.')),
      );
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lecture = widget.lecture;
    final failed = lecture.status == LectureStatus.failed;
    final pause = ref.watch(lecturePauseProvider);
    final now = ref.watch(pauseClockProvider)();
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              failed ? Icons.error_outline : Icons.hourglass_top,
              size: 48,
              color: failed
                  ? Theme.of(context).colorScheme.error
                  : Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 12),
            Text(
              failed ? 'No notes for this lecture' : 'Notes are on the way',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            LectureStatusBadge(lecture: lecture, pause: pause, now: now),
            if (failed) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _retrying ? null : _retry,
                icon: const Icon(Icons.refresh),
                label: const Text('Try again'),
              ),
            ] else ...[
              const SizedBox(height: 8),
              Text(
                pause != null
                    ? pauseMessage(pause, now)
                    : 'Lectures you open are processed first. This page '
                          'updates when processing finishes.',
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LectureHeader extends StatelessWidget {
  const _LectureHeader({required this.lecture});

  final Lecture lecture;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = [
      if (lecture.suggestedTitle != null) lecture.title,
      if (lecture.slideCount != null) '${lecture.slideCount} slides',
      if (lecture.estimatedMinutes != null)
        '~${lecture.estimatedMinutes} min to study',
    ];
    if (details.isEmpty) return const SizedBox(height: 8);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        details.join(' · '),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.outline,
        ),
      ),
    );
  }
}
