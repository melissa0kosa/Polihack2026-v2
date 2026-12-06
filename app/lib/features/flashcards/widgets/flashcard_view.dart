import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/models/flashcard.dart';
import '../../notes/widgets/citation_chips.dart';
import 'inline_markdown.dart';
import 'paper_bubble.dart';
import 'pencil_swirl.dart';

/// One card: the question in a paper speech bubble, and once flipped the
/// answer in a reply bubble below it, with its sources. Pencil swirls frame
/// it when there is room.
class FlashcardView extends StatelessWidget {
  const FlashcardView({
    super.key,
    required this.card,
    required this.flipped,
    required this.onFlip,
  });

  final Flashcard card;
  final bool flipped;
  final VoidCallback onFlip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = TextStyle(
      fontFamily: 'monospace',
      backgroundColor: theme.colorScheme.surfaceContainerHighest,
    );
    final align = AppPalette.of(context).leftAlignReading
        ? TextAlign.left
        : TextAlign.center;
    // Roomy bubbles, the question set left and the answer right, as in a
    // conversation.
    Widget place(BubbleSide side, double minHeight, Widget bubble) => Align(
      alignment: side == BubbleSide.left
          ? Alignment.centerLeft
          : Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 600, minHeight: minHeight),
        child: bubble,
      ),
    );
    final bubbles = SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          place(
            BubbleSide.left,
            flipped ? 170 : 260,
            PaperBubble(
              side: BubbleSide.left,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _SideLabel(BubbleSide.left),
                  const SizedBox(height: 12),
                  Text.rich(
                    inlineMarkdown(card.front, codeStyle: code),
                    style: theme.textTheme.headlineSmall,
                    textAlign: align,
                  ),
                ],
              ),
            ),
          ),
          if (flipped) ...[
            const SizedBox(height: 4),
            _Appear(
              child: place(
                BubbleSide.right,
                170,
                PaperBubble(
                  side: BubbleSide.right,
                  seed: 2,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _SideLabel(BubbleSide.right),
                      const SizedBox(height: 12),
                      Text.rich(
                        inlineMarkdown(card.back, codeStyle: code),
                        style: theme.textTheme.titleMedium,
                        textAlign: align,
                      ),
                      if (card.citations.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Align(
                          alignment: align == TextAlign.left
                              ? Alignment.centerLeft
                              : Alignment.center,
                          child: CitationChips(citations: card.citations),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, c) {
        final framed = c.maxWidth >= 560;
        final body = Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: flipped ? null : onFlip,
            borderRadius: BorderRadius.circular(24),
            child: bubbles,
          ),
        );
        if (!framed) return body;
        // Swirls as tall as the card area allows, centred beside it.
        final swirl = (c.maxHeight.isFinite ? c.maxHeight * 0.8 : 300).clamp(
          160.0,
          340.0,
        );
        return Row(
          children: [
            PencilSwirl(mirrored: true, width: swirl / 2.5),
            const SizedBox(width: 16),
            Expanded(child: body),
            const SizedBox(width: 16),
            PencilSwirl(width: swirl / 2.5),
          ],
        );
      },
    );
  }
}

/// "Question" or "Answer", as a solid tag at the top of the bubble.
class _SideLabel extends StatelessWidget {
  const _SideLabel(this.side);

  final BubbleSide side;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final question = side == BubbleSide.left;
    return Align(
      alignment: question ? Alignment.centerLeft : Alignment.centerRight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.ink,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                question ? Icons.help_outline : Icons.lightbulb_outline,
                size: 16,
                color: palette.raised,
              ),
              const SizedBox(width: 6),
              Text(
                question ? 'Question' : 'Answer',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: palette.raised,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fades and slides the answer in when the card flips.
class _Appear extends StatelessWidget {
  const _Appear({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * 12),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
