import 'package:material_ui/material_ui.dart';

/// Why the student is studying (#79). Only the exam goal can be planned
/// until the planner has the other modes (#93).
class GoalOptions extends StatelessWidget {
  const GoalOptions({super.key});

  static const _goals = [
    (Icons.event, 'Exam coming up', 'Learn, review, then mock exams', true),
    (Icons.directions_run, 'Catch up', 'I fell behind', false),
    (Icons.trending_flat, 'Keep up', 'Follow along this semester', false),
    (Icons.replay, 'Revise', 'I learned it before', false),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (icon, title, subtitle, available) in _goals)
          SizedBox(
            width: 220,
            child: Card(
              margin: EdgeInsets.zero,
              color: available ? scheme.primaryContainer : null,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Opacity(
                  opacity: available ? 1 : 0.6,
                  child: Row(
                    children: [
                      Icon(icon),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              available ? subtitle : '$subtitle · coming soon',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (available) const Icon(Icons.check_circle),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
