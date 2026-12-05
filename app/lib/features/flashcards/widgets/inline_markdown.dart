import 'package:material_ui/material_ui.dart';

final _inline = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');

/// Card text with the inline Markdown the worker may use (contracts §2.6):
/// `**bold**` and `` `code` ``. Anything else is shown as typed.
TextSpan inlineMarkdown(String text, {required TextStyle codeStyle}) {
  final spans = <TextSpan>[];
  var start = 0;
  for (final match in _inline.allMatches(text)) {
    if (match.start > start) {
      spans.add(TextSpan(text: text.substring(start, match.start)));
    }
    final bold = match.group(1);
    spans.add(
      bold != null
          ? TextSpan(
              text: bold,
              style: const TextStyle(fontWeight: FontWeight.bold),
            )
          : TextSpan(text: match.group(2), style: codeStyle),
    );
    start = match.end;
  }
  if (start < text.length) spans.add(TextSpan(text: text.substring(start)));
  return TextSpan(children: spans);
}
