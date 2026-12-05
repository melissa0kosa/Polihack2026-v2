import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/db/study_plan_repository.dart';
import '../data/plan_format.dart';

/// A plan task with a checkbox to tick it off and a button to open it.
class TaskTile extends StatelessWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.courseId,
    required this.lectureTitles,
    required this.onDone,
    this.courseName,
  });

  final StudyTaskView task;
  final String courseId;
  final Map<String, String> lectureTitles;
  final ValueChanged<bool>? onDone;

  /// Shown first in the subtitle when tasks of several courses are listed.
  final String? courseName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = taskTitle(task, lectureTitles);
    final route = taskRoute(courseId, task);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Checkbox(
          value: task.isDone,
          semanticLabel: 'Done: $title',
          onChanged: onDone == null ? null : (v) => onDone!(v ?? false),
        ),
        title: Text(
          title,
          style: task.isDone
              ? TextStyle(
                  decoration: TextDecoration.lineThrough,
                  color: theme.colorScheme.outline,
                )
              : null,
        ),
        subtitle: Row(
          children: [
            Icon(taskIcon(task.type), size: 16),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                [
                  ?courseName,
                  formatMinutes(task.estimatedMinutes),
                  phaseName(task.phase),
                ].join(' · '),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        trailing: route == null
            ? null
            : IconButton(
                tooltip: 'Open',
                icon: const Icon(Icons.arrow_forward),
                // Push, so the back arrow returns to the plan (#240).
                onPressed: () => context.push(route),
              ),
      ),
    );
  }
}
