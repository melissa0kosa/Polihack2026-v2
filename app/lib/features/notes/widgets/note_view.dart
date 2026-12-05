import 'package:material_ui/material_ui.dart';

import '../../../core/models/citation.dart';
import '../../../core/models/note.dart';
import 'citation_chips.dart';

/// Renders a [Note]: summary, sections with bullets, key concepts, glossary
/// and likely exam topics. Built lazily so long notes scroll smoothly.
class NoteView extends StatelessWidget {
  const NoteView({super.key, required this.note, this.header});

  final Note note;

  /// Shown above the note, e.g. lecture metadata.
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final content = note.content;
    final items = <Widget>[
      ?header,
      if (!note.verified) const _UnverifiedBanner(),
      if (content.summary case final summary?) ...[
        const _Heading('Summary'),
        _Paragraph(text: summary.text, citations: summary.citations),
      ],
      for (final section in content.sections) ...[
        _Heading(section.heading),
        for (final bullet in section.bullets) _BulletItem(bullet: bullet),
      ],
      if (content.keyConcepts.isNotEmpty) ...[
        const _Heading('Key concepts'),
        for (final concept in content.keyConcepts)
          _ConceptCard(concept: concept),
      ],
      if (content.glossary.isNotEmpty) ...[
        const _Heading('Glossary'),
        for (final entry in content.glossary) _GlossaryItem(entry: entry),
      ],
      if (content.examTopics.isNotEmpty) ...[
        const _Heading('Likely exam topics'),
        for (final topic in content.examTopics) _ExamTopicItem(topic: topic),
      ],
      const SizedBox(height: 32),
    ];

    return Directionality(
      textDirection: note.isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: SelectionArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            // A comfortable reading width.
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              itemCount: items.length,
              itemBuilder: (context, i) => items[i],
            ),
          ),
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
  );
}

TextStyle? _body(BuildContext context) =>
    Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.55);

class _Paragraph extends StatelessWidget {
  const _Paragraph({required this.text, required this.citations});

  final String text;
  final List<Citation> citations;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(text, style: _body(context)),
      const SizedBox(height: 6),
      CitationChips(citations: citations),
    ],
  );
}

class _BulletItem extends StatelessWidget {
  const _BulletItem({required this.bullet});

  final NoteBullet bullet;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 10, right: 12, left: 4),
            child: Icon(
              Icons.circle,
              size: 6,
              color: theme.colorScheme.primary,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: bullet.text),
                      if (!bullet.verified)
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(start: 6),
                            child: Tooltip(
                              message: 'Not verified against the source',
                              child: Icon(
                                Icons.warning_amber_rounded,
                                size: 18,
                                color: theme.colorScheme.tertiary,
                                semanticLabel:
                                    'Not verified against the source',
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  style: _body(context),
                ),
                const SizedBox(height: 4),
                CitationChips(citations: bullet.citations),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ConceptCard extends StatelessWidget {
  const _ConceptCard({required this.concept});

  final KeyConcept concept;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(concept.term, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(concept.explanation, style: _body(context)),
            if (concept.example case final example?
                when example.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Example: $example',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontStyle: FontStyle.italic,
                  height: 1.5,
                ),
              ),
            ],
            const SizedBox(height: 8),
            CitationChips(citations: concept.citations),
          ],
        ),
      ),
    );
  }
}

class _GlossaryItem extends StatelessWidget {
  const _GlossaryItem({required this.entry});

  final GlossaryEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final original = entry.originalTerm;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: entry.term,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (original != null && original.isNotEmpty)
                  TextSpan(
                    text: '  ($original)',
                    style: TextStyle(color: theme.colorScheme.outline),
                  ),
                TextSpan(text: ': ${entry.definition}'),
              ],
            ),
            style: _body(context),
          ),
          const SizedBox(height: 4),
          CitationChips(citations: entry.citations),
        ],
      ),
    );
  }
}

class _ExamTopicItem extends StatelessWidget {
  const _ExamTopicItem({required this.topic});

  final ExamTopic topic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 2, end: 12),
            child: Icon(Icons.flag_outlined, color: theme.colorScheme.primary),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(topic.topic, style: theme.textTheme.titleMedium),
                if (topic.why.isNotEmpty)
                  Text(topic.why, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 4),
                CitationChips(citations: topic.citations),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UnverifiedBanner extends StatelessWidget {
  const _UnverifiedBanner();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: theme.colorScheme.tertiaryContainer,
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: theme.colorScheme.onTertiaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Some points could not be checked against the lecture. '
                'They are marked with a warning sign; use the source links '
                'to check them.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onTertiaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
