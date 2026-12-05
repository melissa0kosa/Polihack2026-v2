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
    PlanGoal.exam => 'Learn it all, then practise',
    PlanGoal.catchUp => 'Finish lectures I missed',
    PlanGoal.keepUp => 'Study each lecture as it comes',
    PlanGoal.revise => 'Refresh what I learned',
  };

  @override
  Widget build(BuildContext context) {
    // An even grid (2 × 2, or 1 column when narrow) so the cards line up
    // with the form instead of leaving a ragged gap on the right.
    return LayoutBuilder(
      builder: (context, c) {
        final columns = c.maxWidth >= 480 ? 2 : 1;
        final goals = PlanGoal.values;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var r = 0; r < goals.length; r += columns) ...[
              if (r > 0) const SizedBox(height: 8),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var k = 0; k < columns; k++) ...[
                      if (k > 0) const SizedBox(width: 8),
                      Expanded(
                        child: r + k < goals.length
                            ? _card(context, goals[r + k])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _card(BuildContext context, PlanGoal goal) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = goal == value;
    return Card(
      margin: EdgeInsets.zero,
      color: selected ? scheme.primaryContainer : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: enabled ? () => onChanged(goal) : null,
        child: Semantics(
          selected: selected,
          button: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(icon(goal), color: selected ? scheme.primary : null),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        goalName(goal),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(subtitle(goal), style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                // Radio-style marker: always there, filled when chosen, so
                // the cards read as "pick one".
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 20,
                  color: selected ? scheme.primary : scheme.outline,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
