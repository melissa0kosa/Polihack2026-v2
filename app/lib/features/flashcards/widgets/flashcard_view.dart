import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/models/flashcard.dart';
import '../../shell/study_pattern.dart';
import '../../notes/widgets/citation_chips.dart';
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
    return PatternedSurface.plain(
      child: InkWell(
        onTap: flipped ? null : onFlip,
        child: flipped ? _content(theme, code, align) : _question(theme, code),
      ),
    );
  }

  /// Before the flip: the question alone, centred in the card.
  Widget _question(ThemeData theme, TextStyle code) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 40),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: constraints.maxHeight.isFinite
              ? (constraints.maxHeight - 80).clamp(0, double.infinity)
              : 0,
        ),
        child: Center(
          child: Text.rich(
            inlineMarkdown(card.front, codeStyle: code),
            style: theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );

  Widget _content(ThemeData theme, TextStyle code, TextAlign align) =>
      SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 40, 24, 40),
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
