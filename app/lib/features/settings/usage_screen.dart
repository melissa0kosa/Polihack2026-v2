import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../study_plan/data/plan_format.dart';
import 'data/usage_stats.dart';

/// What you've done in Sparq (#299), from this device's data.
class UsageScreen extends ConsumerWidget {
  const UsageScreen({super.key});

  static const path = '/settings/usage';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final body = switch (ref.watch(usageStatsProvider)) {
      AsyncData(value: final s) => _Stats(stats: s),
      AsyncError() => const Center(child: Text('Could not read your usage.')),
      _ => const Center(child: CircularProgressIndicator()),
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Usage')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: body,
        ),
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.stats});

  final UsageStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        _Heading('This week'),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _Tile(
              icon: Icons.timer_outlined,
              value: s.minutesThisWeek == 0
                  ? '0 min'
                  : formatMinutes(s.minutesThisWeek),
              label: 'Studied',
            ),
            _Tile(
              icon: Icons.style_outlined,
              value: '${s.reviewsThisWeek}',
              label: 'Cards reviewed',
            ),
          ],
        ),
        const SizedBox(height: 24),
        _Heading('All time'),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _Tile(
              icon: Icons.description_outlined,
              value: '${s.lecturesReady}',
              label: 'Lectures ready',
            ),
            _Tile(
              icon: Icons.hourglass_empty,
              value: '${s.lecturesWaiting}',
              label: 'Lectures waiting',
            ),
            _Tile(
              icon: Icons.layers_outlined,
              value: '${s.flashcards}',
              label: 'Flashcards',
            ),
            _Tile(
              icon: Icons.quiz_outlined,
              value: '${s.quizzesTaken}',
              label: 'Quizzes taken',
            ),
          ],
        ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(text, style: Theme.of(context).textTheme.titleLarge),
  );
}

/// One number with its label.
class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.value, required this.label});

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 170,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: 8),
              Text(value, style: theme.textTheme.headlineSmall),
              Text(label, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}
