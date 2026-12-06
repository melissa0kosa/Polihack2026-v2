import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../app/theme_mode.dart';
import '../data/today_session.dart';
import 'section_card.dart';
import '../../../app/theme_soft.dart';

/// "How much time do you have?": pick a length, adjust blocks by 5 minutes,
/// tick them off and watch the time left shrink.
class ScheduleBuilder extends ConsumerWidget {
  const ScheduleBuilder({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final session = ref.watch(todaySessionProvider);
    final notifier = ref.read(todaySessionProvider.notifier);
    final planned = session.plannedMinutes;
    final left = planned - session.doneMinutes;
    final diff = planned - session.length;
    final animate = !MediaQuery.disableAnimationsOf(context);

    return SectionCard(
      icon: Icons.timer_outlined,
      title: 'Session length',
      subtitle: 'How long can you study now?',
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final m in UserPrefs.sessionLengths)
              ChoiceChip(
                label: Text('${m}m'),
                selected: session.length == m,
                showCheckmark: false,
                onSelected: (_) => notifier.pickLength(m),
              ),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('$left', style: theme.textTheme.displaySmall),
            const SizedBox(width: 6),
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('min left', style: theme.textTheme.titleSmall),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  diff == 0
                      ? '$planned of ${session.length} min planned'
                      : '$planned min planned (${diff > 0 ? '+' : ''}$diff)',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.end,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TweenAnimationBuilder<double>(
          tween: Tween(end: planned == 0 ? 0 : session.doneMinutes / planned),
          duration: animate ? const Duration(milliseconds: 350) : Duration.zero,
          curve: Curves.easeOutCubic,
          builder: (context, v, _) => LinearProgressIndicator(value: v),
        ),
        const SizedBox(height: 16),
        for (final (i, block) in session.blocks.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _BlockRow(
              block: block,
              onToggle: () => notifier.toggle(i),
              onMinus: () => notifier.adjust(i, -5),
              onPlus: () => notifier.adjust(i, 5),
            ),
          ),
      ],
    );
  }
}

class _BlockRow extends StatelessWidget {
  const _BlockRow({
    required this.block,
    required this.onToggle,
    required this.onMinus,
    required this.onPlus,
  });

  final StudyBlock block;
  final VoidCallback onToggle;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final path = block.kind.path;
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: block.done ? p.accentSoft : p.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Soft.hairline(p.border)),
        boxShadow: Soft.shadows(context),
      ),
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
      child: Row(
        children: [
          Checkbox(value: block.done, onChanged: (_) => onToggle()),
          Icon(block.kind.icon, size: 18, color: p.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              block.title,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: block.done ? p.muted : p.ink,
                decoration: block.done ? TextDecoration.lineThrough : null,
                decorationColor: p.muted,
              ),
            ),
          ),
          if (path != null && !block.done)
            IconButton(
              tooltip: 'Open',
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.arrow_forward, size: 18, color: p.accent),
              onPressed: () => context.go(path),
            ),
          _StepButton(
            label: '-5m',
            onTap: block.minutes > 5 && !block.done ? onMinus : null,
          ),
          SizedBox(
            width: 52,
            child: Text(
              '${block.minutes}m',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge?.copyWith(
                color: p.ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          _StepButton(label: '+5m', onTap: block.done ? null : onPlus),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        minimumSize: const Size(0, 32),
        foregroundColor: p.subtle,
        textStyle: Theme.of(context).textTheme.labelMedium,
      ),
      child: Text(label),
    );
  }
}
