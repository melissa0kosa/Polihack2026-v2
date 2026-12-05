import 'package:material_ui/material_ui.dart';

import '../../../core/models/citation.dart';
import 'citation_dialog.dart';

/// One small chip per citation ("Slide 12", "30:34"). Tapping opens the
/// source at that place.
class CitationChips extends StatelessWidget {
  const CitationChips({super.key, required this.citations});

  final List<Citation> citations;

  @override
  Widget build(BuildContext context) {
    if (citations.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final citation in citations)
          ActionChip(
            avatar: Icon(
              citation.slide != null ? Icons.slideshow : Icons.play_circle,
              size: 16,
            ),
            label: Text(citation.label),
            labelStyle: Theme.of(context).textTheme.labelSmall,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            tooltip: 'Open source: ${citation.label}',
            onPressed: () => showCitationDialog(context, citation),
          ),
      ],
    );
  }
}
