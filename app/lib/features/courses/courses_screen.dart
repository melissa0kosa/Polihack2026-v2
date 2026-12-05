import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/course.dart';
import '../../core/models/lecture.dart';
import '../chat/chat_feature.dart';
import 'data/courses_providers.dart';
import 'widgets/course_color.dart';
import 'widgets/process_course_button.dart';
import 'widgets/processing_pause_banner.dart';
import 'widgets/state_views.dart';
import 'widgets/sync_sources_bar.dart';

/// List of the user's courses.
class CoursesScreen extends ConsumerWidget {
  const CoursesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final courses = ref.watch(coursesProvider);
    final isDemo = ref.watch(coursesRepositoryProvider).isDemo;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Courses'),
        actions: [
          // A label, not a chip: it isn't something to click.
          if (isDemo)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 16,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Demo data',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ],
              ),
            ),
          // In the header, where the page's main action belongs on desktop
          // (not a floating button over the list).
          if (courses case AsyncData(value: final list) when list.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: MediaQuery.sizeOf(context).width < 600
                  ? IconButton.filled(
                      onPressed: () => context.go('/courses/start'),
                      tooltip: 'Start learning a subject',
                      icon: const Icon(Icons.add),
                    )
                  : FilledButton.icon(
                      onPressed: () => context.go('/courses/start'),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Start learning a subject'),
                    ),
            ),
        ],
      ),
      body: Column(
        children: [
          const MaxWidth(child: SyncSourcesBar()),
          Expanded(child: _body(context, ref, courses)),
        ],
      ),
    );
  }

  Widget _body(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<Course>> courses,
  ) {
    return switch (courses) {
      AsyncData(value: final list) when list.isEmpty => MessageView(
        icon: Icons.school_outlined,
        title: 'No courses yet',
        message:
            'Search for a subject. We find it in Moodle or your folders and '
            'set it up.',
        actionLabel: 'Start learning a subject',
        onAction: () => context.go('/courses/start'),
      ),
      AsyncData(value: final list) => MaxWidth(
        child: Column(
          children: [
            const ProcessingPauseBanner(),
            Expanded(
              child: ListView.separated(
                // Room for the floating button below the last course.
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
                itemCount: list.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) => _CourseCard(course: list[i]),
              ),
            ),
          ],
        ),
      ),
      AsyncError() => ErrorView(
        what: 'courses',
        onRetry: () => ref.invalidate(coursesProvider),
      ),
      _ => const LoadingView(),
    };
  }
}

class _CourseCard extends ConsumerWidget {
  const _CourseCard({required this.course});

  final Course course;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final color = courseColor(course.color, theme.colorScheme.primary);
    final lectures = ref.watch(lecturesProvider(course.id)).value;

    final code = course.code;
    // The course colour as a quiet spine, toned towards the palette so stock
    // colours don't clash with it.
    final spine = Color.lerp(color, theme.colorScheme.primary, 0.35)!;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/courses/${Uri.encodeComponent(course.id)}'),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 4, color: spine),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Flexible(
                            child: Text(
                              course.name,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: theme.colorScheme.onSurface,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (code != null && code.isNotEmpty) ...[
                            const SizedBox(width: 10),
                            Text(
                              code,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 16,
                        runSpacing: 2,
                        children: [
                          if (lectures != null)
                            Text(
                              lectureSummary(lectures),
                              style: theme.textTheme.bodySmall,
                            ),
                          _SourceLabel(course: course),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Center(
                child: ProcessCourseButton(course: course, lectures: lectures),
              ),
              if (chatEnabled)
                Center(
                  child: IconButton(
                    tooltip: 'Ask about ${course.name}',
                    icon: const Icon(Icons.forum_outlined),
                    onPressed: () => context.push(
                      '/courses/${Uri.encodeComponent(course.id)}/chat',
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Icon(
                  Icons.chevron_right,
                  color: theme.colorScheme.outline,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// e.g. "5 lectures · 2 processing · 1 failed".
String lectureSummary(List<Lecture> lectures) {
  int count(bool Function(Lecture) test) => lectures.where(test).length;
  final active = count(
    (l) =>
        l.status == LectureStatus.queued ||
        l.status == LectureStatus.processing,
  );
  final failed = count((l) => l.status == LectureStatus.failed);
  return [
    lectures.length == 1 ? '1 lecture' : '${lectures.length} lectures',
    if (active > 0) '$active processing',
    if (failed > 0) '$failed failed',
  ].join(' · ');
}

/// "From Moodle" / "From folder …": ties each course to its source.
class _SourceLabel extends StatelessWidget {
  const _SourceLabel({required this.course});

  final Course course;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, text) = switch (course.source) {
      CourseSource.moodle => (Icons.school_outlined, 'From Moodle'),
      CourseSource.folder => (
        Icons.cloud_sync_outlined,
        course.folderPath == null
            ? 'From a synced folder'
            : 'From folder ${_lastPart(course.folderPath!)}',
      ),
      CourseSource.manual => (Icons.edit_outlined, 'Added by hand'),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium,
          ),
        ),
      ],
    );
  }

  static String _lastPart(String path) {
    final parts = path.split(RegExp(r'[\\/]')).where((p) => p.isNotEmpty);
    return parts.isEmpty ? path : '“${parts.last}”';
  }
}
