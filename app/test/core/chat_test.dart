import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/models/chat.dart';

const lectureId = '0015abfe-2fec-532b-b597-6af72d7fcc92';

void main() {
  test('ChatReply parses the contract example', () {
    final reply = ChatReply.fromJson({
      'answer':
          'Prevention makes deadlock impossible by breaking one of the four '
          'conditions in advance [1], for example numbering resources [2].',
      'citations': [
        {
          'lecture_id': lectureId,
          'slide': null,
          'start_sec': 31.2,
          'end_sec': 74.0,
          'quote': 'If you break any one of these four conditions…',
        },
        {
          'lecture_id': lectureId,
          'slide': null,
          'start_sec': 74.0,
          'end_sec': 112.5,
        },
      ],
      'grounded': true,
      'model': 'gemini-3.7-flash',
    });
    expect(reply.citations, hasLength(2));
    expect(reply.citations.first.startSec, 31.2);
    expect(reply.grounded, isTrue);
    expect(reply.model, 'gemini-3.7-flash');
  });

  test('ChatReply tolerates missing fields', () {
    final reply = ChatReply.fromJson({'grounded': false});
    expect(reply.answer, '');
    expect(reply.citations, isEmpty);
    expect(reply.grounded, isFalse);
  });

  group('ChatTurn.forRequest', () {
    ChatTurn u(String c) => ChatTurn(ChatRole.user, c);
    ChatTurn a(String c) => ChatTurn(ChatRole.assistant, c);

    test('keeps the last 12 turns, starting with a user turn', () {
      final history = [
        for (var i = 0; i < 10; i++) ...[u('q$i'), a('a$i')],
        u('last'),
      ];
      final turns = ChatTurn.forRequest(history);
      expect(turns.length, lessThanOrEqualTo(chatMaxTurns));
      expect(turns.first.role, ChatRole.user);
      expect(turns.last.content, 'last');
      expect(turns.map((t) => t.content).take(2), ['q5', 'a5']);
    });

    test('cuts long messages and drops empty ones', () {
      final turns = ChatTurn.forRequest([u('x' * 5000), a('   '), u('next')]);
      expect(turns.first.content.length, chatMaxChars);
      expect(turns.map((t) => t.role), [ChatRole.user, ChatRole.user]);
      expect(turns.last.toJson(), {'role': 'user', 'content': 'next'});
    });
  });

  test('ChatMessage round-trips and falls back on unknown roles', () {
    final json = <String, Object?>{
      'id': 'm1',
      'course_id': 'c',
      'lecture_id': null,
      'role': 'assistant',
      'content': 'Answer [1]',
      'citations': [
        {'lecture_id': lectureId, 'slide': 3},
      ],
      'grounded': false,
      'created_at': '2026-12-05T10:00:00.000Z',
    };
    final message = ChatMessage.fromJson(json);
    expect(message.role, ChatRole.assistant);
    expect(message.turn.content, 'Answer [1]');
    expect(message.toJson(), json);
    expect(
      ChatMessage.fromJson({...json, 'role': 'system'}).role,
      ChatRole.user,
    );
  });

  group('builds_on (v11)', () {
    final item = {
      'lecture_id': lectureId,
      'concept_id': 'k2',
      'term': 'Resource allocation graph',
      'link': 'prerequisite',
    };

    test('ChatReply parses it, skipping invalid items', () {
      final reply = ChatReply.fromJson({
        'answer': 'a',
        'builds_on': [
          item,
          {'lecture_id': lectureId, 'concept_id': 'k3'}, // no term
          {...item, 'term': '  '},
          'not an object',
        ],
      });
      expect(reply.buildsOn, hasLength(1));
      final b = reply.buildsOn.single;
      expect(b.lectureId, lectureId);
      expect(b.conceptId, 'k2');
      expect(b.term, 'Resource allocation graph');
      expect(b.link, 'prerequisite');
    });

    test('is empty when absent or null (older workers)', () {
      expect(ChatReply.fromJson({'answer': 'a'}).buildsOn, isEmpty);
      expect(
        ChatReply.fromJson({'answer': 'a', 'builds_on': null}).buildsOn,
        isEmpty,
      );
    });

    test('a stored message keeps it', () {
      final message = ChatMessage(
        id: 'm1',
        courseId: 'c1',
        role: ChatRole.assistant,
        content: 'a',
        createdAt: DateTime.utc(2026, 12, 6),
        buildsOn: [BuildsOn.fromJson(item)!],
      );
      final back = ChatMessage.fromJson(message.toJson());
      expect(back.buildsOn.single.term, 'Resource allocation graph');
      expect(back.buildsOn.single.link, 'prerequisite');

      final plain = ChatMessage.fromJson(
        {...message.toJson()}..remove('builds_on'),
      );
      expect(plain.buildsOn, isEmpty);
    });
  });
}
