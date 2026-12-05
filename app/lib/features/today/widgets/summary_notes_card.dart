import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/models/note.dart';
import 'section_card.dart';

/// Scannable lecture summary: the overview, key takeaways and definitions.
class SummaryNotesCard extends StatelessWidget {
  const SummaryNotesCard({super.key, required this.note, required this.title});

  final Note note;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final content = note.content;
    final takeaways = [
      for (final s in content.sections)
        if (s.bullets.isNotEmpty) s.bullets.first.text,
    ].take(4).toList();
    final definitions = content.glossary.take(3).toList();

    return SectionCard(
      icon: Icons.notes_outlined,
      title: 'Lecture summary',
      subtitle: title,
      trailing: const SoftTag('Sample lecture'),
      children: [
        if (content.summary case final summary?)
          Text(summary.text, style: theme.textTheme.bodyMedium),
        if (takeaways.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text('KEY TAKEAWAYS', style: theme.textTheme.labelSmall),
          const SizedBox(height: 10),
          for (final (i, t) in takeaways.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: p.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: p.border),
                    ),
                    child: Text(
                      '${i + 1}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: p.subtle,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(_plain(t), style: theme.textTheme.bodyMedium),
                  ),
                ],
              ),
            ),
        ],
        if (definitions.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('DEFINITIONS', style: theme.textTheme.labelSmall),
          const SizedBox(height: 10),
          for (final d in definitions)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border(left: BorderSide(color: p.subtle, width: 3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(d.term, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(_plain(d.definition), style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// Drops inline Markdown markers (`**`, backticks) for the compact view.
String _plain(String s) => s.replaceAll('**', '').replaceAll('`', '');
