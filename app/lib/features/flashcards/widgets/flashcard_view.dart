import 'package:material_ui/material_ui.dart';

import '../../../core/models/flashcard.dart';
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
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: flipped ? null : onFlip,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text.rich(
                inlineMarkdown(card.front, codeStyle: code),
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              if (flipped) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Divider(),
                ),
                Text.rich(
                  inlineMarkdown(card.back, codeStyle: code),
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                if (card.citations.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Center(child: CitationChips(citations: card.citations)),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
