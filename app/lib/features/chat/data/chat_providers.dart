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

/// What the user sees for a chat error code (contracts §3.6). [retryTime] is
/// when `quota_exceeded` ends, from [chatRetryTime] (e.g. "at 16:00").
String chatErrorMessage(String? code, {String? retryTime}) => switch (code) {
  'network_error' => 'No connection. Chat needs the internet.',
  'timeout' => 'The answer is taking too long. Try again.',
  'not_found' => 'No processed lectures to ask yet.',
  'not_ready' =>
    'These lectures were processed before chat existed. Process them again '
        'to ask about them.',
  'unauthorized' => 'Sign in to use chat.',
  'quota_exceeded' when retryTime != null =>
    'The AI limit is reached for now. Try again $retryTime.',
  'quota_exceeded' => 'The AI limit is reached for now. Try again later.',
  'chat_unavailable' => 'Chat with lectures is not connected yet.',
  null => 'This question has no answer yet.',
  _ => 'Could not get an answer right now. Try again.',
};

/// When to try again after `quota_exceeded`, in the user's words: "at 16:00"
/// today, "tomorrow at 08:00", or null if [retryAt] is missing, past or later.
/// [formatTime] formats a local time of day.
String? chatRetryTime(
  DateTime? retryAt, {
  required DateTime now,
  required String Function(DateTime local) formatTime,
}) {
  if (retryAt == null || !retryAt.isAfter(now)) return null;
  final at = retryAt.toLocal();
  final today = now.toLocal();
  // Calendar days, compared as UTC dates so a DST change cannot shift them.
  final days = DateTime.utc(
    at.year,
    at.month,
    at.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  return switch (days) {
    0 => 'at ${formatTime(at)}',
    1 => 'tomorrow at ${formatTime(at)}',
    _ => null,
  };
}
