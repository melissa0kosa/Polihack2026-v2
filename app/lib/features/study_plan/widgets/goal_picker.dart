import 'package:material_ui/material_ui.dart';

import '../../../core/planner/planner.dart';
import '../data/plan_format.dart';

/// The four study goals (#79, #93) as selectable cards.
class GoalPicker extends StatelessWidget {
  const GoalPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final PlanGoal value;
  final ValueChanged<PlanGoal> onChanged;
  final bool enabled;

  static IconData icon(PlanGoal goal) => switch (goal) {
    PlanGoal.exam => Icons.event,
    PlanGoal.catchUp => Icons.directions_run,
    PlanGoal.keepUp => Icons.trending_flat,
    PlanGoal.revise => Icons.replay,
  };

  static String subtitle(PlanGoal goal) => switch (goal) {
    PlanGoal.exam => 'Learn, review, then mock exams',
    PlanGoal.catchUp => 'I fell behind',
    PlanGoal.keepUp => 'Follow along this semester',
    PlanGoal.revise => 'I learned it before',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final goal in PlanGoal.values)
          SizedBox(
            width: 220,
            child: Card(
              margin: EdgeInsets.zero,
              color: goal == value ? scheme.primaryContainer : null,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: goal == value ? scheme.primary : scheme.outlineVariant,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: enabled ? () => onChanged(goal) : null,
                child: Semantics(
                  selected: goal == value,
                  button: true,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Icon(icon(goal)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                goalName(goal),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                subtitle(goal),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        if (goal == value) const Icon(Icons.check_circle),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
