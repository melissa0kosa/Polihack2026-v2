import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/models/flashcard.dart';
import '../../flashcards/widgets/flourish.dart';
import '../../shell/study_pattern.dart';
import '../data/today_session.dart';
import 'section_card.dart';

/// A small deck: click or Space flips, then "Still learning" or "Got it".
class FlashcardDeck extends ConsumerStatefulWidget {
  const FlashcardDeck({super.key, required this.cards});

  final List<Flashcard> cards;

  @override
  ConsumerState<FlashcardDeck> createState() => _FlashcardDeckState();
}

class _FlashcardDeckState extends ConsumerState<FlashcardDeck> {
  final _focus = FocusNode(debugLabel: 'deck');
  // Cards mastered earlier today stay out of the queue.
  late List<Flashcard> _queue = [
    for (final c in widget.cards)
      if (!ref.read(todaySessionProvider).mastered.contains(c.id)) c,
  ];
  bool _flipped = false;

  TodaySessionNotifier get _session => ref.read(todaySessionProvider.notifier);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _flip() {
    if (_queue.isEmpty) return;
    setState(() => _flipped = !_flipped);
    _focus.requestFocus();
  }

  void _mark(bool gotIt) {
    if (_queue.isEmpty) return;
    setState(() {
      final card = _queue.removeAt(0);
      if (gotIt) {
        _session.master(card.id);
      } else {
        _queue.add(card); // Comes back at the end of the deck.
      }
      _flipped = false;
    });
    if (_queue.isEmpty) _session.completeNext(BlockKind.flashcards);
    _focus.requestFocus();
  }

  void _reset() {
    _session.resetCards();
    setState(() {
      _queue = [...widget.cards];
      _flipped = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = widget.cards.length;
    final mastered = ref
        .watch(todaySessionProvider)
        .mastered
        .where((id) => widget.cards.any((c) => c.id == id))
        .length;
    final card = _queue.firstOrNull;

    return SectionCard(
      icon: Icons.style_outlined,
      title: 'Flashcards',
      subtitle: 'Click or press Space to flip',
      trailing: SoftTag('$mastered / $total mastered'),
      children: [
        LinearProgressIndicator(value: total == 0 ? 0 : mastered / total),
        const SizedBox(height: 16),
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): _flip,
            const SingleActivator(LogicalKeyboardKey.digit1): () =>
                _mark(false),
            const SingleActivator(LogicalKeyboardKey.digit2): () => _mark(true),
          },
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            child: SizedBox(
              height: 260,
              child: card == null
                  ? _DoneView(onReset: _reset, total: total)
                  : GestureDetector(
                      onTap: _flip,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: _FlipCard(
                          key: ValueKey(card.id),
                          card: card,
                          flipped: _flipped,
                        ),
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: card != null && _flipped ? () => _mark(false) : null,
                icon: const Icon(Icons.replay, size: 18),
                label: const Text('Still learning'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: card != null && _flipped ? () => _mark(true) : null,
                icon: const Icon(Icons.check, size: 18),
                label: const Text('Got it'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Space: flip · 1: still learning · 2: got it',
          style: theme.textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

class _FlipCard extends StatelessWidget {
  const _FlipCard({super.key, required this.card, required this.flipped});

  final Flashcard card;
  final bool flipped;

  @override
  Widget build(BuildContext context) {
    final pattern = StudyPattern.forId(card.id);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: flipped ? math.pi : 0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 420),
      curve: Curves.easeInOutCubic,
      builder: (context, angle, _) {
        final showBack = angle > math.pi / 2;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0012)
            ..rotateY(angle),
          child: Transform(
            alignment: Alignment.center,
            // Un-mirrors the back side.
            transform: Matrix4.identity()..rotateY(showBack ? math.pi : 0),
            child: _Face(
              pattern: showBack ? _next(pattern) : pattern,
              label: showBack ? 'Answer' : 'Question',
              text: showBack ? card.back : card.front,
              big: !showBack,
            ),
          ),
        );
      },
    );
  }

  static StudyPattern _next(StudyPattern p) =>
      StudyPattern.values[(p.index + 1) % StudyPattern.values.length];
}

class _Face extends StatelessWidget {
  const _Face({
    required this.pattern,
    required this.label,
    required this.text,
    required this.big,
  });

  final StudyPattern pattern;
  final String label;
  final String text;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final style = big ? theme.textTheme.titleLarge : theme.textTheme.bodyLarge;
    return PatternedSurface(
      pattern: pattern,
      color: big ? p.raised : p.background,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: p.leftAlignReading
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            Center(child: Flourish(color: p.muted)),
            const SizedBox(height: 6),
            Text(label, style: theme.textTheme.labelSmall),
            Expanded(
              child: Align(
                alignment: p.leftAlignReading
                    ? Alignment.centerLeft
                    : Alignment.center,
                child: SingleChildScrollView(
                  child: Text(
                    text.replaceAll('**', '').replaceAll('`', ''),
                    style: style,
                    textAlign: p.leftAlignReading
                        ? TextAlign.left
                        : TextAlign.center,
                  ),
                ),
              ),
            ),
            Center(child: Flourish(color: p.muted, upsideDown: true)),
          ],
        ),
      ),
    );
  }
}

class _DoneView extends StatelessWidget {
  const _DoneView({required this.onReset, required this.total});

  final VoidCallback onReset;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PatternedSurface(
      pattern: StudyPattern.arcs,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.check_circle_outline,
              size: 40,
              color: AppPalette.of(context).ink,
            ),
            const SizedBox(height: 12),
            Text(
              total == 0 ? 'No cards yet' : 'All $total cards mastered',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            if (total > 0)
              OutlinedButton(onPressed: onReset, child: const Text('Go again')),
          ],
        ),
      ),
    );
  }
}
