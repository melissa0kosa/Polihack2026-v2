import 'dart:async';

import '../../../core/models/chat.dart';
import '../../../core/worker_client/worker_models.dart';

/// Asks the worker (contracts §3.3). Throws [WorkerException] with the §3.6
/// codes (`not_found`, `not_ready`, `generation_failed`, `network_error`,
/// `timeout`, …).
abstract interface class ChatService {
  Future<ChatReply> ask({
    required String courseId,
    required List<ChatTurn> messages,
    required List<String> lectureIds,
    required String outputLanguage,
  });
}

/// Used until `WorkerClient.chat` (#72) is connected.
class UnavailableChatService implements ChatService {
  const UnavailableChatService();

  @override
  Future<ChatReply> ask({
    required String courseId,
    required List<ChatTurn> messages,
    required List<String> lectureIds,
    required String outputLanguage,
  }) async => throw const WorkerException(
    'chat_unavailable',
    'Chat with lectures is not connected yet.',
  );
}

/// Canned answers about the demo lectures, for `DEMO_DATA=true`.
class DemoChatService implements ChatService {
  DemoChatService({this.delay = const Duration(milliseconds: 900)});

  final Duration delay;

  @override
  Future<ChatReply> ask({
    required String courseId,
    required List<ChatTurn> messages,
    required List<String> lectureIds,
    required String outputLanguage,
  }) async {
    await Future<void>.delayed(delay);
    if (lectureIds.isEmpty) {
      throw const WorkerException('not_found', 'No ready lectures.');
    }
    final question = messages.last.content.toLowerCase();
    if (const ['weather', 'recipe', 'football'].any(question.contains)) {
      return const ChatReply(
        answer:
            'Your lectures do not cover this, so I would rather not guess. '
            'Try asking about the course material.',
        grounded: false,
        model: 'demo',
      );
    }
    final lecture = lectureIds.first;
    return ChatReply.fromJson({
      'answer':
          'A **heap** is a complete binary tree where every parent is <= its '
          'children, so the minimum is always at the root [1].\n\n'
          '- `insert` adds the item at the end and sifts it up: **O(log n)** '
          '[2]\n'
          '- `extract-min` moves the last item to the root and sifts it '
          'down: **O(log n)** [2]',
      'citations': [
        {
          'lecture_id': lecture,
          'slide': 6,
          'quote':
              'A heap is a complete binary tree that satisfies the heap '
              'property',
        },
        {'lecture_id': lecture, 'slide': 14},
      ],
      'grounded': true,
      'model': 'demo',
    });
  }
}
