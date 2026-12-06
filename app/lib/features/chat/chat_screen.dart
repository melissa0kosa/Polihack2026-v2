import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/chat.dart';
import '../../core/models/lecture.dart';
import '../../core/worker_client/worker_models.dart';
import '../courses/data/courses_providers.dart';
import '../courses/widgets/state_views.dart';
import '../quiz/data/quiz_session.dart' show newUuid;
import 'data/chat_providers.dart';
import 'widgets/message_bubble.dart';

const _suggestions = [
  'Summarize the main ideas',
  'What is likely to be on the exam?',
  'Explain the hardest concept simply',
];

/// Ask questions about a course's processed lectures, or one lecture
/// (`lectureId`). Answers come only from the user's lectures, with sources
/// (contracts §3.3). History stays on this device.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.courseId, this.lectureId});

  final String courseId;
  final String? lectureId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  bool _waiting = false;

  /// Error code of the last failed request, shown with a retry button.
  String? _errorCode;

  /// When `quota_exceeded` ends, if the worker said (contracts §3.6).
  DateTime? _retryAt;

  ChatThread get _thread =>
      (courseId: widget.courseId, lectureId: widget.lectureId);

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  /// Ready lectures to answer from: the course's, or only the asked one.
  List<Lecture> _readyLectures(List<Lecture> all) => [
    for (final l in all)
      if (l.status == LectureStatus.ready &&
          (widget.lectureId == null || l.id == widget.lectureId))
        l,
  ];

  Future<void> _send(String text, List<ChatMessage> thread) async {
    final question = text.trim();
    if (question.isEmpty || _waiting) return;
    final message = ChatMessage(
      id: newUuid(ref.read(chatRandomProvider)),
      courseId: widget.courseId,
      lectureId: widget.lectureId,
      role: ChatRole.user,
      content: question.length > chatMaxChars
          ? question.substring(0, chatMaxChars)
          : question,
      createdAt: ref.read(chatClockProvider)(),
    );
    _input.clear();
    _inputFocus.requestFocus();
    try {
      await ref.read(chatHistoryRepositoryProvider).add(message);
    } catch (_) {
      if (mounted) _input.text = question;
      _snack('Could not save your question. Try again.');
      return;
    }
    await _ask([...thread, message]);
  }

  Future<void> _ask(List<ChatMessage> thread) async {
    final lectures = _readyLectures(
      ref.read(lecturesProvider(widget.courseId)).value ?? const [],
    );
    setState(() {
      _waiting = true;
      _errorCode = null;
      _retryAt = null;
    });
    try {
      final reply = await ref
          .read(chatServiceProvider)
          .ask(
            courseId: widget.courseId,
            messages: ChatTurn.forRequest([for (final m in thread) m.turn]),
            lectureIds: [for (final l in lectures) l.id],
            outputLanguage: lectures.firstOrNull?.outputLanguage ?? 'en',
          )
          .timeout(chatTimeout);
      await ref
          .read(chatHistoryRepositoryProvider)
          .add(
            ChatMessage(
              id: newUuid(ref.read(chatRandomProvider)),
              courseId: widget.courseId,
              lectureId: widget.lectureId,
              role: ChatRole.assistant,
              content: reply.answer,
              citations: reply.citations,
              grounded: reply.grounded,
              buildsOn: reply.buildsOn,
              createdAt: ref.read(chatClockProvider)(),
            ),
          );
    } on WorkerException catch (e) {
      _errorCode = e.code;
      _retryAt = e.retryAt;
    } on TimeoutException {
      _errorCode = 'timeout';
    } catch (_) {
      _errorCode = 'unknown';
    }
    if (mounted) setState(() => _waiting = false);
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear this chat?'),
        content: const Text('The questions and answers are deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref
        .read(chatHistoryRepositoryProvider)
        .clearThread(widget.courseId, lectureId: widget.lectureId);
    if (mounted) setState(() => _errorCode = null);
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final course = ref.watch(courseProvider(widget.courseId)).value;
    final lectures = ref.watch(lecturesProvider(widget.courseId));
    final messages = ref.watch(chatThreadProvider(_thread));
    final allLectures = lectures.value ?? const <Lecture>[];
    final ready = _readyLectures(allLectures);
    final asked = widget.lectureId == null
        ? null
        : allLectures.where((l) => l.id == widget.lectureId).firstOrNull;
    final subtitle = asked?.title ?? course?.name;
    final language = ready.firstOrNull?.outputLanguage ?? 'en';
    final rtl = const {
      'ar',
      'he',
      'fa',
      'ur',
    }.contains(language.split('-').first);
    final thread = messages.value ?? const <ChatMessage>[];

    final Widget body = switch (messages) {
      AsyncError() => ErrorView(
        what: 'this chat',
        onRetry: () => ref.invalidate(chatThreadProvider(_thread)),
      ),
      AsyncData() => _conversation(
        thread,
        lectureTitles: {for (final l in allLectures) l.id: l.title},
        rtl: rtl,
        canAsk: ready.isNotEmpty,
        loadingLectures: lectures.isLoading,
      ),
      _ => const LoadingView(),
    };

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(asked == null ? 'Ask your lectures' : 'Ask this lecture'),
            if (subtitle != null)
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          if (thread.isNotEmpty)
            IconButton(
              tooltip: 'Clear chat',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: _waiting ? null : _clear,
            ),
        ],
      ),
      body: body,
    );
  }

  Widget _conversation(
    List<ChatMessage> thread, {
    required Map<String, String> lectureTitles,
    required bool rtl,
    required bool canAsk,
    required bool loadingLectures,
  }) {
    final theme = Theme.of(context);
    final unanswered =
        !_waiting && thread.isNotEmpty && thread.last.role == ChatRole.user;

    // Newest at the bottom: the list is reversed.
    final items = <Widget>[
      if (_waiting) const _Thinking(),
      if (unanswered)
        _ErrorBubble(
          message: chatErrorMessage(
            _errorCode,
            retryTime: chatRetryTime(
              _retryAt,
              now: ref.read(chatClockProvider)(),
              formatTime: (t) =>
                  MaterialLocalizations.of(context).formatTimeOfDay(
                    TimeOfDay.fromDateTime(t),
                    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(
                      context,
                    ),
                  ),
            ),
          ),
          onRetry: canAsk ? () => _ask(thread) : null,
        ),
      for (final m in thread.reversed)
        MessageBubble(
          key: ValueKey(m.id),
          message: m,
          lectureTitles: lectureTitles,
          rtl: rtl,
        ),
    ];

    return Column(
      children: [
        Expanded(
          child: thread.isEmpty && !_waiting
              ? _EmptyChat(
                  canAsk: canAsk,
                  loading: loadingLectures,
                  onSuggestion: (s) => _send(s, thread),
                )
              : ListView(
                  reverse: true,
                  padding: const EdgeInsets.all(16),
                  children: items,
                ),
        ),
        const Divider(height: 1),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.enter): () =>
                          _send(_input.text, thread),
                    },
                    child: TextField(
                      controller: _input,
                      focusNode: _inputFocus,
                      enabled: canAsk,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      inputFormatters: [
                        LengthLimitingTextInputFormatter(chatMaxChars),
                      ],
                      decoration: InputDecoration(
                        hintText: canAsk
                            ? 'Ask a question (Shift+Enter for a new line)'
                            : 'No processed lectures to ask yet',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ListenableBuilder(
                  listenable: _input,
                  builder: (context, _) => IconButton.filled(
                    tooltip: 'Send',
                    icon: const Icon(Icons.send),
                    onPressed:
                        canAsk && !_waiting && _input.text.trim().isNotEmpty
                        ? () => _send(_input.text, thread)
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!canAsk && !loadingLectures)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Chat answers from processed lectures only.',
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({
    required this.canAsk,
    required this.loading,
    required this.onSuggestion,
  });

  final bool canAsk;
  final bool loading;
  final ValueChanged<String> onSuggestion;

  @override
  Widget build(BuildContext context) {
    if (loading) return const LoadingView();
    if (!canAsk) {
      return const MessageView(
        icon: Icons.forum_outlined,
        title: 'Nothing to ask yet',
        message:
            'Chat answers from your processed lectures. Ask again once a '
            'lecture is ready.',
      );
    }
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.forum_outlined,
              size: 48,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text('Ask about your lectures', style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            const Text(
              'Answers come only from your own lectures, with the slide or '
              'moment they are from.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final s in _suggestions)
                  ActionChip(label: Text(s), onPressed: () => onSuggestion(s)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Thinking extends StatelessWidget {
  const _Thinking();

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 10),
          Text('Looking through your lectures…'),
        ],
      ),
    ),
  );
}

class _ErrorBubble extends StatelessWidget {
  const _ErrorBubble({required this.message, required this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 18, color: scheme.onErrorContainer),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                message,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
            if (onRetry != null)
              TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
