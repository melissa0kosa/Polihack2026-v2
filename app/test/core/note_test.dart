import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/models/citation.dart';
import 'package:study_app/core/models/note.dart';

const lectureId = '4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00';

/// `note` from the contracts §3.3 `GET /v1/lectures/{id}/notes` example.
final contractNote = <String, Object?>{
  'id': '1f2e3d4c-5b6a-4978-8695-a4b3c2d1e0f9',
  'lecture_id': lectureId,
  'language': 'en',
  'verified': true,
  'model': 'claude-sonnet-5-5',
  'generated_at': '2026-12-05T14:03:00Z',
  'content': {
    'summary': {
      'text':
          'This lecture introduces binary heaps and how they implement '
          'priority queues efficiently.',
      'citations': [
        {'lecture_id': lectureId, 'slide': 2},
      ],
    },
    'sections': [
      {
        'id': 's1',
        'heading': 'What is a heap?',
        'bullets': [
          {
            'id': 's1b1',
            'text': 'A binary heap is a complete binary tree.',
            'citations': [
              {
                'lecture_id': lectureId,
                'slide': 5,
                'quote': 'Un heap este un arbore binar complet',
              },
            ],
            'verified': true,
          },
        ],
      },
    ],
    'key_concepts': [
      {
        'id': 'k1',
        'term': 'Heap property',
        'explanation': 'Every parent node is ordered relative to its children.',
        'example': 'In [1, 3, 2, 7, 4] ...',
        'citations': [
          {'lecture_id': lectureId, 'slide': 6},
        ],
      },
    ],
    'glossary': [
      {
        'term': 'Sift-down',
        'definition': 'Moving a node down the tree.',
        'original_term': 'cernere în jos',
        'citations': [
          {'lecture_id': lectureId, 'slide': 14},
        ],
      },
    ],
    'exam_topics': [
      {
        'id': 'e1',
        'topic': 'Time complexity of insert and extract-min',
        'why': 'The lecturer said this is asked every year.',
        'citations': [
          {'lecture_id': lectureId, 'slide': 30},
        ],
      },
    ],
  },
};

void main() {
  test('parses the contract example', () {
    final note = Note.fromJson(contractNote);
    expect(note.verified, isTrue);
    expect(note.generatedAt, DateTime.utc(2026, 12, 5, 14, 3));
    final c = note.content;
    expect(c.summary!.citations.single.slide, 2);
    expect(
      c.sections.single.bullets.single.citations.single.quote,
      'Un heap este un arbore binar complet',
    );
    expect(c.keyConcepts.single.example, 'In [1, 3, 2, 7, 4] ...');
    expect(c.glossary.single.originalTerm, 'cernere în jos');
    expect(c.examTopics.single.citations.single.slide, 30);
    expect(note.isRtl, isFalse);
  });

  test('toJson round-trips the contract example', () {
    final json = Note.fromJson(contractNote).toJson();
    expect(json['generated_at'], '2026-12-05T14:03:00.000Z');
    // Through real JSON text, as it is stored and sent.
    final again = Note.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    );
    expect(again.toJson(), json);
    expect(
      (json['content']! as Map)['sections'],
      (contractNote['content']! as Map)['sections'],
    );
  });

  test('missing or malformed content parses as empty', () {
    final note = Note.fromJson({
      'id': 'n',
      'lecture_id': 'l',
      'content': {
        'summary': 'not an object',
        'sections': 'nope',
        'glossary': [42, null],
        'key_concepts': [
          {'term': 'Only a term'},
        ],
      },
    });
    expect(note.content.summary, isNull);
    expect(note.content.sections, isEmpty);
    expect(note.content.glossary, isEmpty);
    expect(note.content.keyConcepts.single.explanation, '');
    expect(note.verified, isFalse);

    expect(
      Note.fromJson({'id': 'n', 'lecture_id': 'l'}).content.isEmpty,
      isTrue,
    );
  });

  test('bullets without "verified" count as not verified', () {
    final bullet = NoteBullet.fromJson({'id': 'b', 'text': 't'});
    expect(bullet.verified, isFalse);
  });

  test('right-to-left languages', () {
    Note withLanguage(String lang) =>
        Note.fromJson({...contractNote, 'language': lang});
    for (final rtl in ['ar', 'he', 'fa', 'ur', 'ar-EG']) {
      expect(withLanguage(rtl).isRtl, isTrue, reason: rtl);
    }
    for (final ltr in ['en', 'ro', 'hi']) {
      expect(withLanguage(ltr).isRtl, isFalse, reason: ltr);
    }
  });

  group('citations', () {
    test('formatTimestamp', () {
      expect(formatTimestamp(0), '00:00');
      expect(formatTimestamp(65), '01:05');
      expect(formatTimestamp(1834.5), '30:34');
      expect(formatTimestamp(3599.9), '59:59');
      expect(formatTimestamp(3600), '1:00:00');
      expect(formatTimestamp(3725), '1:02:05');
      expect(formatTimestamp(-5), '00:00');
      expect(formatTimestamp(double.nan), '00:00');
    });

    test('label', () {
      Citation c({int? slide, double? start}) =>
          Citation(lectureId: 'l', slide: slide, startSec: start);
      expect(c(slide: 12).label, 'Slide 12');
      expect(c(start: 1834.5).label, '30:34');
      expect(c(slide: 12, start: 1834.5).label, 'Slide 12 · 30:34');
      expect(c().label, 'Source');
    });

    test('parseCitations skips malformed entries', () {
      final list = parseCitations([
        {'lecture_id': 'l', 'slide': 3},
        'junk',
        null,
      ]);
      expect(list.single.slide, 3);
      expect(parseCitations(null), isEmpty);
    });
  });
}
