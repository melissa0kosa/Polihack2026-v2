import 'citation.dart';
import 'enum_parsing.dart';

/// Chat with lectures (contracts §3.3, `POST /v1/courses/{id}/chat`).

/// Most turns sent with one request.
const chatMaxTurns = 12;

/// Longest message content sent; longer ones are cut.
const chatMaxChars = 4000;

enum ChatRole { user, assistant }

/// One message as sent to the worker.
class ChatTurn {
  const ChatTurn(this.role, this.content);

  final ChatRole role;
  final String content;

  Map<String, Object?> toJson() => {'role': role.name, 'content': content};

  /// The request's `messages`: the last [chatMaxTurns] turns, each cut to
  /// [chatMaxChars], starting with a user turn when one exists in that window.
  /// Empty turns are skipped.
  static List<ChatTurn> forRequest(List<ChatTurn> history) {
    final turns = [
      for (final t in history)
        if (t.content.trim().isNotEmpty)
          ChatTurn(
            t.role,
            t.content.length > chatMaxChars
                ? t.content.substring(0, chatMaxChars)
                : t.content,
          ),
    ];
    var recent = turns.length > chatMaxTurns
        ? turns.sublist(turns.length - chatMaxTurns)
        : turns;
    final firstUser = recent.indexWhere((t) => t.role == ChatRole.user);
    if (firstUser > 0) recent = recent.sublist(firstUser);
    return recent;
  }
}

/// The worker's answer.
class ChatReply {
  const ChatReply({
    required this.answer,
    this.citations = const [],
    this.grounded = true,
    this.model,
  });

  factory ChatReply.fromJson(Map<String, Object?> json) => ChatReply(
    answer: json['answer'] as String? ?? '',
    citations: parseCitations(json['citations']),
    grounded: json['grounded'] as bool? ?? true,
    model: json['model'] as String?,
  );

  /// Markdown; `[n]` refers to `citations[n-1]`.
  final String answer;
  final List<Citation> citations;

  /// False when the lectures do not cover the question.
  final bool grounded;
  final String? model;
}

/// A stored chat message (local only, not synced). Assistant messages carry
/// the reply's citations and `grounded`.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.courseId,
    required this.role,
    required this.content,
    required this.createdAt,
    this.lectureId,
    this.citations = const [],
    this.grounded = true,
  });

  factory ChatMessage.fromJson(Map<String, Object?> json) => ChatMessage(
    id: json['id']! as String,
    courseId: json['course_id']! as String,
    lectureId: json['lecture_id'] as String?,
    role: parseEnum(ChatRole.values, json['role'], ChatRole.user),
    content: json['content'] as String? ?? '',
    citations: parseCitations(json['citations']),
    grounded: json['grounded'] as bool? ?? true,
    createdAt: DateTime.parse(json['created_at']! as String),
  );

  final String id;
  final String courseId;

  /// Set when the chat is about one lecture ("ask this lecture").
  final String? lectureId;
  final ChatRole role;
  final String content;
  final List<Citation> citations;
  final bool grounded;
  final DateTime createdAt;

  ChatTurn get turn => ChatTurn(role, content);

  Map<String, Object?> toJson() => {
    'id': id,
    'course_id': courseId,
    'lecture_id': lectureId,
    'role': role.name,
    'content': content,
    'citations': [for (final c in citations) c.toJson()],
    'grounded': grounded,
    'created_at': createdAt.toUtc().toIso8601String(),
  };
}
