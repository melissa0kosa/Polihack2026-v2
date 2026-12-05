import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../app/theme_mode.dart';
import 'section_card.dart';

/// One block of a study session.
class StudyBlock {
  StudyBlock(this.title, this.minutes, {this.icon = Icons.circle_outlined});

  final String title;
  final IconData icon;
  int minutes;
  bool done = false;
}

/// The default plan for a session of [minutes].
List<StudyBlock> blocksFor(int minutes) => switch (minutes) {
  25 => [
    StudyBlock('Review flashcards', 10, icon: Icons.style_outlined),
    StudyBlock('Skim lecture summary', 10, icon: Icons.notes_outlined),
    StudyBlock('Quick quiz', 5, icon: Icons.quiz_outlined),
  ],
  45 => [
    StudyBlock('Review flashcards', 15, icon: Icons.style_outlined),
    StudyBlock('Read lecture notes', 20, icon: Icons.notes_outlined),
    StudyBlock('Quick quiz', 10, icon: Icons.quiz_outlined),
  ],
  _ => [
    StudyBlock('Review flashcards', 20, icon: Icons.style_outlined),
    StudyBlock('Read lecture notes', 30, icon: Icons.notes_outlined),
    StudyBlock('Break', 10, icon: Icons.local_cafe_outlined),
    StudyBlock('Quick quiz', 15, icon: Icons.quiz_outlined),
    StudyBlock('Weak topics', 15, icon: Icons.track_changes_outlined),
  ],
};

/// "How much time do you have?": pick a length, adjust blocks by 5 minutes,
/// tick them off and watch the time left shrink.
class ScheduleBuilder extends ConsumerStatefulWidget {
  const ScheduleBuilder({super.key});

  @override
  ConsumerState<ScheduleBuilder> createState() => _ScheduleBuilderState();
}

class _ScheduleBuilderState extends ConsumerState<ScheduleBuilder> {
  // Starts at the default session length from Settings.
  late int _length = ref.read(userPrefsProvider).sessionMinutes;
  late List<StudyBlock> _blocks = blocksFor(_length);

  int get _planned => _blocks.fold(0, (a, b) => a + b.minutes);
  int get _done =>
      _blocks.where((b) => b.done).fold(0, (a, b) => a + b.minutes);

  void _pick(int minutes) => setState(() {
    _length = minutes;
    _blocks = blocksFor(minutes);
  });

  void _adjust(StudyBlock block, int delta) => setState(() {
    block.minutes = (block.minutes + delta).clamp(5, 120);
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final left = _planned - _done;
    final diff = _planned - _length;

    return SectionCard(
      icon: Icons.timer_outlined,
      title: 'Time-left schedule',
      subtitle: 'How long can you study right now?',
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final m in UserPrefs.sessionLengths)
              ChoiceChip(
                label: Text('${m}m'),
                selected: _length == m,
                showCheckmark: false,
                onSelected: (_) => _pick(m),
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
                      ? '$_planned of $_length min planned'
                      : '$_planned min planned (${diff > 0 ? '+' : ''}$diff)',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.end,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TweenAnimationBuilder<double>(
          tween: Tween(end: _planned == 0 ? 0 : _done / _planned),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
          builder: (context, v, _) => LinearProgressIndicator(value: v),
        ),
        const SizedBox(height: 16),
        for (final block in _blocks)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _BlockRow(
              block: block,
              palette: p,
              onToggle: () => setState(() => block.done = !block.done),
              onMinus: () => _adjust(block, -5),
              onPlus: () => _adjust(block, 5),
            ),
          ),
      ],
    );
  }
}

class _BlockRow extends StatelessWidget {
  const _BlockRow({
    required this.block,
    required this.palette,
    required this.onToggle,
    required this.onMinus,
    required this.onPlus,
  });

  final StudyBlock block;
  final AppPalette palette;
  final VoidCallback onToggle;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = palette;
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: block.done ? p.accentSoft : p.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
      child: Row(
        children: [
          Checkbox(value: block.done, onChanged: (_) => onToggle()),
          Icon(block.icon, size: 18, color: p.muted),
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
