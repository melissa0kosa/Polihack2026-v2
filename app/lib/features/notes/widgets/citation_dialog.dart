import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/citation.dart';
import '../data/notes_providers.dart';

Future<void> showCitationDialog(BuildContext context, Citation citation) =>
    showDialog<void>(
      context: context,
      builder: (_) => CitationDialog(citation: citation),
    );

/// Shows where a note came from: the slide image and/or the time range of
/// the recording, plus the quoted source text.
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
              if (citation.slide != null) ...[
                const SizedBox(height: 16),
                _SlidePreview(
                  lectureId: citation.lectureId,
                  slide: citation.slide!,
                ),
              ],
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

class _SlidePreview extends ConsumerStatefulWidget {
  const _SlidePreview({required this.lectureId, required this.slide});

  final String lectureId;
  final int slide;

  @override
  ConsumerState<_SlidePreview> createState() => _SlidePreviewState();
}

class _SlidePreviewState extends ConsumerState<_SlidePreview> {
  late final Future<Uint8List?> _image = ref
      .read(slideImageLoaderProvider)
      .load(widget.lectureId, widget.slide);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainer,
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(8),
        ),
        child: FutureBuilder<Uint8List?>(
          future: _image,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final bytes = snapshot.data;
            if (snapshot.hasError || bytes == null || bytes.isEmpty) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.slideshow, color: theme.colorScheme.outline),
                    const SizedBox(height: 8),
                    Text(
                      'Slide ${widget.slide}: preview not available',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              );
            }
            return ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                semanticLabel: 'Slide ${widget.slide}',
                errorBuilder: (_, _, _) =>
                    const Center(child: Text('Slide image could not be shown')),
              ),
            );
          },
        ),
      ),
    );
  }
}
