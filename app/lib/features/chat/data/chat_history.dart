import 'dart:async';

import '../../../core/models/chat.dart';

/// Stored chat messages (local only, not synced). A thread is a course
/// (`lectureId` null) or one lecture of it. Streams emit the current value
/// first and again after each change.
abstract interface class ChatHistoryRepository {
  /// Messages of one thread, oldest first.
  Stream<List<ChatMessage>> watchThread(String courseId, {String? lectureId});

  Future<void> add(ChatMessage message);

  /// Deletes one thread.
  Future<void> clearThread(String courseId, {String? lectureId});
}

/// [ChatHistoryRepository] kept in memory: until the local database stores
/// chats, history lasts until the app closes.
class InMemoryChatHistoryRepository implements ChatHistoryRepository {
  InMemoryChatHistoryRepository([List<ChatMessage> messages = const []])
    : _messages = [...messages];

  final List<ChatMessage> _messages;
  final _changes = StreamController<void>.broadcast();

  bool _inThread(ChatMessage m, String courseId, String? lectureId) =>
      m.courseId == courseId && m.lectureId == lectureId;

  @override
  Stream<List<ChatMessage>> watchThread(String courseId, {String? lectureId}) {
    List<ChatMessage> read() =>
        _messages.where((m) => _inThread(m, courseId, lectureId)).toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    StreamSubscription<void>? sub;
    late final StreamController<List<ChatMessage>> controller;
    controller = StreamController(
      onListen: () {
        controller.add(read());
        sub = _changes.stream.listen((_) => controller.add(read()));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> add(ChatMessage message) async {
    _messages
      ..removeWhere((m) => m.id == message.id)
      ..add(message);
    _notify();
  }

  @override
  Future<void> clearThread(String courseId, {String? lectureId}) async {
    _messages.removeWhere((m) => _inThread(m, courseId, lectureId));
    _notify();
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> dispose() => _changes.close();
}
