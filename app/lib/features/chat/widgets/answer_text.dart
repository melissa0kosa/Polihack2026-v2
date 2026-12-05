import 'package:material_ui/material_ui.dart';

import '../../../core/models/citation.dart';

final _inline = RegExp(r'`([^`]+)`|\*\*(.+?)\*\*|\*([^*\s][^*]*?)\*|\[(\d+)\]');

/// Inline spans of one line: `code`, **bold**, *italic* and `[n]` citation
/// markers.
/// A marker becomes a tappable source when `citations[n-1]` exists and
/// [isTappable] allows it; otherwise it stays plain text, as do markers
/// inside code (contracts §3.3).
List<InlineSpan> answerSpans(
  String line, {
  required List<Citation> citations,
  required bool Function(Citation) isTappable,
  required void Function(int index) onCitation,
  required TextStyle codeStyle,
  required Color markerColor,
}) {
  final spans = <InlineSpan>[];
  var start = 0;
  for (final m in _inline.allMatches(line)) {
    if (m.start > start) {
      spans.add(TextSpan(text: line.substring(start, m.start)));
    }
    start = m.end;
    if (m.group(1) case final code?) {
      spans.add(TextSpan(text: code, style: codeStyle));
    } else if (m.group(2) case final bold?) {
      spans.add(
        TextSpan(
          text: bold,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      );
    } else if (m.group(3) case final italic?) {
      spans.add(
        TextSpan(
          text: italic,
          style: const TextStyle(fontStyle: FontStyle.italic),
        ),
      );
    } else {
      final n = int.parse(m.group(4)!);
      final valid = n >= 1 && n <= citations.length;
      if (valid && isTappable(citations[n - 1])) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _Marker(
              number: n,
              color: markerColor,
              onTap: () => onCitation(n - 1),
            ),
          ),
        );
      } else {
        spans.add(TextSpan(text: m.group(0)));
      }
    }
  }
  if (start < line.length) spans.add(TextSpan(text: line.substring(start)));
  return spans;
}

/// An answer as paragraphs, `- ` / `* ` bullets and `#` headings, with
/// [answerSpans] inside each line.
class AnswerText extends StatelessWidget {
  const AnswerText({
    super.key,
    required this.text,
    required this.citations,
    required this.isTappable,
    required this.onCitation,
  });

  final String text;
  final List<Citation> citations;
  final bool Function(Citation) isTappable;
  final void Function(int index) onCitation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = TextStyle(
      fontFamily: 'monospace',
      backgroundColor: theme.colorScheme.surfaceContainerHighest,
    );
    List<InlineSpan> spans(String line) => answerSpans(
      line,
      citations: citations,
      isTappable: isTappable,
      onCitation: onCitation,
      codeStyle: code,
      markerColor: theme.colorScheme.primary,
    );

    final children = <Widget>[];
    for (final raw in text.split('\n')) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        if (children.isNotEmpty) children.add(const SizedBox(height: 8));
        continue;
      }
      final bullet = RegExp(r'^\s*[-*]\s+').firstMatch(line);
      final heading = RegExp(r'^#{1,6}\s+').firstMatch(line);
      if (bullet != null) {
        children.add(
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4, top: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('•  '),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: spans(line.substring(bullet.end))),
                  ),
                ),
              ],
            ),
          ),
        );
      } else if (heading != null) {
        children.add(
          Text.rich(
            TextSpan(children: spans(line.substring(heading.end))),
            style: theme.textTheme.titleSmall,
          ),
        );
      } else {
        children.add(Text.rich(TextSpan(children: spans(line))));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}

class _Marker extends StatelessWidget {
  const _Marker({
    required this.number,
    required this.color,
    required this.onTap,
  });

  final int number;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Open source $number',
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(
          border: Border.all(color: color),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text('$number', style: TextStyle(color: color, fontSize: 12)),
      ),
    ),
  );
}
