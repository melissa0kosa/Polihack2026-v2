import '../../../core/models/chat.dart';
import '../../../core/worker_client/worker_client.dart';
import 'chat_service.dart';

/// Chat answered by the worker (`POST /v1/courses/{course_id}/chat`, contracts §3.3; #144).
///
/// Errors are the worker's contract codes, passed through as [WorkerException]s
/// (`not_found`, `not_ready`, `generation_failed`, `quota_exceeded` with `retryAt`, …) plus
/// the client's `network_error` / `timeout` / `unauthorized`.
class WorkerChatService implements ChatService {
  const WorkerChatService(this._client);

  final WorkerClient _client;

  @override
  Future<ChatReply> ask({
    required String courseId,
    required List<ChatTurn> messages,
    required List<String> lectureIds,
    required String outputLanguage,
  }) => _client.chat(
    courseId,
    messages: messages,
    lectureIds: lectureIds,
    outputLanguage: outputLanguage,
  );
}
