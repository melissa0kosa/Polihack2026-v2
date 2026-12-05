import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/course.dart';
import '../../core/models/lecture.dart';
import 'data/courses_providers.dart';
import 'widgets/course_color.dart';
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
          if (isDemo)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: Chip(label: Text('Demo data')),
            ),
        ],
      ),
      floatingActionButton: switch (courses) {
        AsyncData(value: final list) when list.isNotEmpty =>
          FloatingActionButton.extended(
            onPressed: () => context.go('/courses/start'),
            icon: const Icon(Icons.add),
            label: const Text('Start learning a subject'),
          ),
        _ => null,
      },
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
            'Tell us what you want to learn: we find the course in Moodle '
            'or your Teams folders and set everything up.',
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

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: CircleAvatar(
          backgroundColor: color,
          foregroundColor: Colors.white,
          child: Text(course.name.isEmpty ? '?' : course.name[0].toUpperCase()),
        ),
        title: Text(course.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                if (course.code != null && course.code!.isNotEmpty)
                  course.code!,
                if (lectures != null) lectureSummary(lectures),
              ].join(' · '),
            ),
            const SizedBox(height: 4),
            _SourceLabel(course: course),
          ],
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.go('/courses/${Uri.encodeComponent(course.id)}'),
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
