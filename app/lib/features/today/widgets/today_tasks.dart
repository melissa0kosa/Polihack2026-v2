import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/db/study_plan_repository.dart';
import '../../../core/models/course.dart';
import '../../courses/data/courses_providers.dart';
import '../../study_plan/data/plan_format.dart';
import '../../study_plan/data/study_plan_providers.dart';
import '../../study_plan/widgets/task_tile.dart';
import '../../../app/theme_soft.dart';

/// Today's tasks from every course's study plan, to tick off right here.
class TodayTasks extends ConsumerWidget {
  const TodayTasks({super.key});

  /// The most tasks listed; the rest are counted, with a link to the plan.
  static const shown = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final palette = AppPalette.of(context);
    final today = planToday(ref);
    final courses = ref.watch(coursesProvider).value ?? const <Course>[];
    final names = {for (final c in courses) c.id: c.name};
    final rows = <(String, StudyTaskView)>[];
    final titles = <String, String>{};
    for (final c in courses) {
      final plan = ref.watch(studyPlanProvider(c.id)).value;
      if (plan == null) continue;
      final tasks = plan.tasksOn(today);
      if (tasks.isEmpty) continue;
      rows.addAll([for (final t in tasks) (c.id, t)]);
      for (final l in ref.watch(lecturesProvider(c.id)).value ?? const []) {
        titles[l.id] = l.title;
      }
    }
    // Open tasks first, then done ones.
    rows.sort((a, b) => (a.$2.isDone ? 1 : 0) - (b.$2.isDone ? 1 : 0));
    final open = rows.where((r) => !r.$2.isDone).toList();
    final left = open.fold<int>(0, (s, r) => s + r.$2.estimatedMinutes);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text("Today's tasks", style: theme.textTheme.titleMedium),
            ),
            if (rows.isNotEmpty)
              Text(
                open.isEmpty
                    ? 'All done'
                    : '${open.length} left · ${formatMinutes(left)}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: palette.subtle,
                ),
              ),
            TextButton(
              onPressed: () => context.go('/plan'),
              child: const Text('Study plan'),
            ),
          ],
        ),
        if (rows.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.raised,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Soft.hairline(palette.border)),
              boxShadow: Soft.shadows(context),
            ),
            child: Row(
              children: [
                Icon(Icons.event_available_outlined, color: palette.muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Nothing planned today.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                OutlinedButton(
                  onPressed: () => context.go('/plan'),
                  child: const Text('Make a plan'),
                ),
              ],
            ),
          )
        else ...[
          for (final (courseId, task) in rows.take(shown))
            TaskTile(
              key: ValueKey(task.id),
              task: task,
              courseId: courseId,
              courseName: names[courseId],
              lectureTitles: titles,
              onDone: (done) => _setDone(context, ref, courseId, task, done),
            ),
          if (rows.length > shown)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 6),
              child: Text(
                '${rows.length - shown} more in your study plan',
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ],
    );
  }

  static Future<void> _setDone(
    BuildContext context,
    WidgetRef ref,
    String courseId,
    StudyTaskView task,
    bool done,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref
          .read(studyPlanRepositoryProvider)
          .setTaskDone(task.id, done: done);
      ref.invalidate(studyPlanProvider(courseId));
    } catch (_) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Could not update the task.')),
        );
    }
  }
}
