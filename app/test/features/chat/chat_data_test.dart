import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/models/chat.dart';
import 'package:study_app/core/models/citation.dart';
import 'package:study_app/features/chat/data/chat_history.dart';
import 'package:study_app/features/chat/data/chat_providers.dart';
import 'package:study_app/features/chat/widgets/answer_text.dart';

ChatMessage msg(String id, String course, {String? lecture, int minute = 0}) =>
    ChatMessage(
      id: id,
      courseId: course,
      lectureId: lecture,
      role: ChatRole.user,
      content: id,
      createdAt: DateTime.utc(2026, 12, 5, 10, minute),
    );

void main() {
  group('answerSpans', () {
    const citations = [
      Citation(lectureId: 'known', slide: 3),
      Citation(lectureId: 'elsewhere', slide: 4),
    ];
    final taps = <int>[];
    List<InlineSpan> spans(String line) => answerSpans(
      line,
      citations: citations,
      isTappable: (c) => c.lectureId == 'known',
      onCitation: taps.add,
      codeStyle: const TextStyle(fontFamily: 'monospace'),
      markerColor: Colors.blue,
    );

    test('valid markers to known lectures become tappable sources', () {
      final s = spans('Heaps are trees [1] with order [2] and more [3].');
      expect(s.whereType<WidgetSpan>(), hasLength(1));
      final text = s.whereType<TextSpan>().map((t) => t.text).join();
      expect(text, 'Heaps are trees  with order [2] and more [3].');
    });

    test('markers inside code stay text; bold and code are styled', () {
      final s = spans('Use `a[1]` and **b** [0]');
      expect(s.whereType<WidgetSpan>(), isEmpty);
      final parts = s.cast<TextSpan>();
      expect(parts.map((p) => p.text), [
        'Use ',
        'a[1]',
        ' and ',
        'b',
        ' ',
        '[0]',
      ]);
      expect(parts.elementAt(1).style!.fontFamily, 'monospace');
      expect(parts.elementAt(3).style!.fontWeight, FontWeight.bold);
    });

    test('*italic* is styled; a lone asterisk stays text', () {
      final parts = spans('the *smaller* child, 2 * 3').cast<TextSpan>();
      expect(parts.map((p) => p.text), ['the ', 'smaller', ' child, 2 * 3']);
      expect(parts.elementAt(1).style!.fontStyle, FontStyle.italic);
    });
  });

  test('history threads are separate per course and lecture', () async {
    final repo = InMemoryChatHistoryRepository([
      msg('b', 'c', minute: 2),
      msg('a', 'c', minute: 1),
      msg('l', 'c', lecture: 'l1'),
      msg('x', 'other'),
    ]);
    addTearDown(repo.dispose);
    expect((await repo.watchThread('c').first).map((m) => m.id), ['a', 'b']);
    expect(
      (await repo.watchThread('c', lectureId: 'l1').first).map((m) => m.id),
      ['l'],
    );
    await repo.clearThread('c');
    expect(await repo.watchThread('c').first, isEmpty);
    expect(await repo.watchThread('c', lectureId: 'l1').first, hasLength(1));
    expect(await repo.watchThread('other').first, hasLength(1));
  });

  test('every error code has a message', () {
    for (final code in [
      'network_error',
      'timeout',
      'not_found',
      'not_ready',
      'unauthorized',
      'chat_unavailable',
      'generation_failed',
      'something_new',
      null,
    ]) {
      expect(chatErrorMessage(code), isNotEmpty, reason: '$code');
    }
    expect(chatErrorMessage('generation_failed'), contains('Try again'));
  });
}
