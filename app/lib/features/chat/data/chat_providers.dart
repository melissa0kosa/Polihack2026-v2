import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/models/chat.dart';
import '../../../core/worker_client/worker_providers.dart';
import 'chat_history.dart';
import 'chat_service.dart';
import 'worker_chat_service.dart';

/// The worker chat (#144). Canned answers with `DEMO_DATA=true`.
final chatServiceProvider = Provider<ChatService>(
  (ref) => AppConfig.fromEnvironment().demoData
      ? DemoChatService()
      : WorkerChatService(ref.watch(workerClientProvider)),
);

/// Chat history, in memory until the local database stores it.
final chatHistoryRepositoryProvider = Provider<ChatHistoryRepository>((ref) {
  final repository = InMemoryChatHistoryRepository();
  ref.onDispose(repository.dispose);
  return repository;
});

/// Clock for message times; tests override it.
final chatClockProvider = Provider<DateTime Function()>(
  (ref) =>
      () => DateTime.now().toUtc(),
);

/// Randomness for message ids; tests override it.
final chatRandomProvider = Provider<Random>((ref) => Random.secure());

typedef ChatThread = ({String courseId, String? lectureId});

final chatThreadProvider = StreamProvider.family<List<ChatMessage>, ChatThread>(
  (ref, thread) => ref
      .watch(chatHistoryRepositoryProvider)
      .watchThread(thread.courseId, lectureId: thread.lectureId),
);

/// How long the app waits for an answer (contracts §3.3: up to 60 s).
const chatTimeout = Duration(seconds: 60);

/// What the user sees for a chat error code (contracts §3.6).
String chatErrorMessage(String? code) => switch (code) {
  'network_error' => 'No connection. Chat needs the internet.',
  'timeout' => 'The answer is taking too long. Try again.',
  'not_found' => 'No processed lectures to ask yet.',
  'not_ready' =>
    'These lectures were processed before chat existed. Process them again '
        'to ask about them.',
  'unauthorized' => 'Sign in to use chat.',
  'quota_exceeded' => 'The AI limit is reached for now. Try again later.',
  'chat_unavailable' => 'Chat with lectures is not connected yet.',
  null => 'This question has no answer yet.',
  _ => 'Could not get an answer right now. Try again.',
};
