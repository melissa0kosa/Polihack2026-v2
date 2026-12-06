import 'package:material_ui/material_ui.dart';

import '../../../core/models/citation.dart';

Future<void> showCitationDialog(BuildContext context, Citation citation) =>
    showDialog<void>(
      context: context,
      builder: (_) => CitationDialog(citation: citation),
    );

/// Shows where a note came from: the slide (in the title) and the quoted source text.
/// No slide picture: the slide number and the exact quote show where it came from.
class CitationDialog extends StatelessWidget {
  const CitationDialog({super.key, required this.citation});

  final Citation citation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = citation.startSec;
    final end = citation.endSec;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(citation.label, style: theme.textTheme.titleLarge),
              if (start != null) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Icon(Icons.play_circle_outline),
                    const SizedBox(width: 8),
                    Text(
                      end != null && end > start
                          ? 'Recording ${formatTimestamp(start)} – '
                                '${formatTimestamp(end)}'
                          : 'Recording at ${formatTimestamp(start)}',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ],
                ),
              ],
              if (citation.quote != null && citation.quote!.isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    border: Border(
                      left: BorderSide(
                        color: theme.colorScheme.primary,
                        width: 3,
                      ),
                    ),
                  ),
                  child: SelectableText(
                    '“${citation.quote}”',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
