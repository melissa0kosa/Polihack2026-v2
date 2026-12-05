import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/chat.dart';
import '../../../core/models/citation.dart';
import '../../notes/widgets/citation_dialog.dart';
import 'answer_text.dart';

/// A user question (right) or an answer with its sources (left).
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.lectureTitles,
    this.rtl = false,
  });

  final ChatMessage message;

  /// Lectures the app has locally; citations to others are plain text.
  final Map<String, String> lectureTitles;
  final bool rtl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isUser = message.role == ChatRole.user;

    bool known(Citation c) => lectureTitles.containsKey(c.lectureId);
    void open(int i) => showCitationDialog(context, message.citations[i]);

    final Widget content;
    if (isUser) {
      content = SelectableText(
        message.content,
        style: TextStyle(color: scheme.onPrimaryContainer),
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!message.grounded)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.info_outline, size: 16, color: scheme.tertiary),
                  const SizedBox(width: 6),
                  Text(
                    'Not covered in your lectures',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.tertiary,
                    ),
                  ),
                ],
              ),
            ),
          AnswerText(
            text: message.content,
            citations: message.citations,
            isTappable: known,
            onCitation: open,
          ),
          if (message.citations.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (var i = 0; i < message.citations.length; i++)
                  _SourceChip(
                    number: i + 1,
                    citation: message.citations[i],
                    lectureTitle: lectureTitles[message.citations[i].lectureId],
                    onTap: () => open(i),
                  ),
              ],
            ),
          ],
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: IconButton(
              tooltip: 'Copy answer',
              icon: const Icon(Icons.copy, size: 16),
              visualDensity: VisualDensity.compact,
              onPressed: () => _copy(context),
            ),
          ),
        ],
      );
    }

    return Align(
      alignment: isUser
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: isUser
                ? scheme.primaryContainer
                : scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Directionality(
            textDirection: !isUser && rtl
                ? TextDirection.rtl
                : Directionality.of(context),
            child: content,
          ),
        ),
      ),
    );
  }

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await Clipboard.setData(ClipboardData(text: message.content));
    } catch (_) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Could not copy the answer.')),
      );
      return;
    }
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Answer copied')));
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({
    required this.number,
    required this.citation,
    required this.lectureTitle,
    required this.onTap,
  });

  final int number;
  final Citation citation;
  final String? lectureTitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = lectureTitle;
    final label = title == null
        ? '$number · ${citation.label}'
        : '$number · $title · ${citation.label}';
    if (title == null) {
      // Not on this device (yet): show where it is, without a preview.
      return Chip(
        label: Text(label),
        labelStyle: Theme.of(context).textTheme.labelSmall,
        visualDensity: VisualDensity.compact,
      );
    }
    return ActionChip(
      avatar: Icon(
        citation.slide != null ? Icons.slideshow : Icons.play_circle,
        size: 16,
      ),
      label: Text(label, overflow: TextOverflow.ellipsis),
      labelStyle: Theme.of(context).textTheme.labelSmall,
      visualDensity: VisualDensity.compact,
      tooltip: 'Open source $number',
      onPressed: onTap,
    );
  }
}
