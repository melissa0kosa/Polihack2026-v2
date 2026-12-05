import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/models/flashcard.dart';
import '../../shell/study_pattern.dart';
import '../../notes/widgets/citation_chips.dart';
import 'flourish.dart';
import 'inline_markdown.dart';

/// One card: the prompt, and once flipped the answer and its sources.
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
    final ornament = AppPalette.of(context).muted;
    Widget edge({required bool bottom}) => Positioned(
      left: 0,
      right: 0,
      top: bottom ? null : _edgeGap,
      bottom: bottom ? _edgeGap : null,
      child: Center(
        child: Flourish(
          color: ornament,
          width: _flourishWidth,
          upsideDown: bottom,
        ),
      ),
    );
    return PatternedSurface(
      pattern: StudyPattern.forId(card.id),
      child: InkWell(
        onTap: flipped ? null : onFlip,
        child: Stack(
          children: [
            Positioned.fill(child: _content(theme, code, align)),
            edge(bottom: false),
            edge(bottom: true),
          ],
        ),
      ),
    );
  }

  static const _flourishWidth = 280.0;
  static const _edgeGap = 14.0;

  /// Room kept clear of the flourishes above and below the text.
  static const _edgeSpace = _edgeGap + _flourishWidth * Flourish.aspect + 12;

  Widget _content(ThemeData theme, TextStyle code, TextAlign align) =>
      SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, _edgeSpace, 24, _edgeSpace),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text.rich(
              inlineMarkdown(card.front, codeStyle: code),
              style: theme.textTheme.headlineSmall,
              textAlign: align,
            ),
            if (flipped) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Divider(),
              ),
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
          ],
        ),
      );
}
