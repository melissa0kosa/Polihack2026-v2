import 'package:material_ui/material_ui.dart';

/// Under the plan's headline (#255): the AI's suggestion, marked as one, and
/// why the plan changed. One change is shown as is; more fold out.
class PlanNotes extends StatelessWidget {
  const PlanNotes({super.key, required this.changes, this.advice});

  /// From `whyPlanChanged`.
  final List<String> changes;

  /// The plan's `advice_text`; null or empty without AI suggestions.
  final String? advice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final advice = this.advice?.trim();
    final hasAdvice = advice != null && advice.isNotEmpty;
    if (!hasAdvice && changes.isEmpty) return const SizedBox.shrink();

    Widget line(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('•  '),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasAdvice)
            ListTile(
              leading: Icon(
                Icons.auto_awesome_outlined,
                color: theme.colorScheme.primary,
              ),
              title: Text('AI suggestion', style: theme.textTheme.labelLarge),
              subtitle: Text(advice, style: theme.textTheme.bodyMedium),
            ),
          if (hasAdvice && changes.isNotEmpty) const Divider(height: 1),
          if (changes.length == 1)
            ListTile(
              leading: const Icon(Icons.tune),
              title: Text(
                'Why the plan changed',
                style: theme.textTheme.labelLarge,
              ),
              subtitle: Text(changes.single, style: theme.textTheme.bodyMedium),
            )
          else if (changes.length > 1)
            Theme(
              // No divider lines when it folds out.
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: const ValueKey('plan-changes'),
                leading: const Icon(Icons.tune),
                title: Text(
                  'Why the plan changed',
                  style: theme.textTheme.labelLarge,
                ),
                subtitle: Text('${changes.length} changes'),
                childrenPadding: const EdgeInsets.fromLTRB(72, 0, 16, 12),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final c in changes) line(c)],
              ),
            ),
        ],
      ),
    );
  }
}
