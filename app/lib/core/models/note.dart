import 'citation.dart';

/// Generated notes for one lecture (contracts §2.5).
class Note {
  const Note({
    required this.id,
    required this.lectureId,
    required this.language,
    required this.content,
    required this.verified,
    required this.model,
    required this.generatedAt,
  });

  factory Note.fromJson(Map<String, Object?> json) => Note(
    id: json['id']! as String,
    lectureId: json['lecture_id']! as String,
    language: json['language'] as String? ?? 'en',
    content: NoteContent.fromJson(
      json['content'] as Map<String, Object?>? ?? const {},
    ),
    verified: json['verified'] as bool? ?? false,
    model: json['model'] as String? ?? '',
    generatedAt:
        DateTime.tryParse(json['generated_at'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  );

  final String id;
  final String lectureId;

  /// BCP-47 code, equal to the lecture's output language.
  final String language;
  final NoteContent content;

  /// True when the faithfulness check passed for every bullet.
  final bool verified;
  final String model;
  final DateTime generatedAt;

  /// Contract JSON (§2.5), the inverse of [Note.fromJson].
  Map<String, Object?> toJson() => {
    'id': id,
    'lecture_id': lectureId,
    'language': language,
    'content': content.toJson(),
    'verified': verified,
    'model': model,
    'generated_at': generatedAt.toUtc().toIso8601String(),
  };

  /// Right-to-left languages per contracts §1.
  bool get isRtl =>
      const {'ar', 'he', 'fa', 'ur'}.contains(language.split('-').first);
}

/// The note body. Missing or malformed parts parse as empty, so a partial
/// note still renders.
class NoteContent {
  const NoteContent({
    this.summary,
    this.sections = const [],
    this.keyConcepts = const [],
    this.glossary = const [],
    this.examTopics = const [],
  });

  factory NoteContent.fromJson(Map<String, Object?> json) {
    final summary = json['summary'];
    return NoteContent(
      summary: summary is Map<String, Object?> && summary['text'] is String
          ? CitedText(
              text: summary['text']! as String,
              citations: parseCitations(summary['citations']),
            )
          : null,
      sections: _items(json['sections'], NoteSection.fromJson),
      keyConcepts: _items(json['key_concepts'], KeyConcept.fromJson),
      glossary: _items(json['glossary'], GlossaryEntry.fromJson),
      examTopics: _items(json['exam_topics'], ExamTopic.fromJson),
    );
  }

  final CitedText? summary;
  final List<NoteSection> sections;
  final List<KeyConcept> keyConcepts;
  final List<GlossaryEntry> glossary;
  final List<ExamTopic> examTopics;

  Map<String, Object?> toJson() => {
    if (summary case final s?) 'summary': s.toJson(),
    'sections': [for (final x in sections) x.toJson()],
    'key_concepts': [for (final x in keyConcepts) x.toJson()],
    'glossary': [for (final x in glossary) x.toJson()],
    'exam_topics': [for (final x in examTopics) x.toJson()],
  };

  bool get isEmpty =>
      summary == null &&
      sections.isEmpty &&
      keyConcepts.isEmpty &&
      glossary.isEmpty &&
      examTopics.isEmpty;
}

List<T> _items<T>(Object? raw, T Function(Map<String, Object?>) parse) => [
  if (raw is List)
    for (final item in raw)
      if (item is Map<String, Object?>) parse(item),
];

String _str(Map<String, Object?> json, String key) =>
    json[key] as String? ?? '';

class CitedText {
  const CitedText({required this.text, this.citations = const []});

  final String text;
  final List<Citation> citations;

  Map<String, Object?> toJson() => {
    'text': text,
    'citations': [for (final c in citations) c.toJson()],
  };
}

class NoteSection {
  const NoteSection({
    required this.id,
    required this.heading,
    this.bullets = const [],
  });

  factory NoteSection.fromJson(Map<String, Object?> json) => NoteSection(
    id: _str(json, 'id'),
    heading: _str(json, 'heading'),
    bullets: _items(json['bullets'], NoteBullet.fromJson),
  );

  final String id;
  final String heading;
  final List<NoteBullet> bullets;

  Map<String, Object?> toJson() => {
    'id': id,
    'heading': heading,
    'bullets': [for (final b in bullets) b.toJson()],
  };
}

class NoteBullet {
  const NoteBullet({
    required this.id,
    required this.text,
    this.citations = const [],
    this.verified = true,
  });

  factory NoteBullet.fromJson(Map<String, Object?> json) => NoteBullet(
    id: _str(json, 'id'),
    text: _str(json, 'text'),
    citations: parseCitations(json['citations']),
    verified: json['verified'] as bool? ?? false,
  );

  final String id;
  final String text;
  final List<Citation> citations;
  final bool verified;

  Map<String, Object?> toJson() => {
    'id': id,
    'text': text,
    'citations': [for (final c in citations) c.toJson()],
    'verified': verified,
  };
}

class KeyConcept {
  const KeyConcept({
    required this.id,
    required this.term,
    required this.explanation,
    this.example,
    this.citations = const [],
  });

  factory KeyConcept.fromJson(Map<String, Object?> json) => KeyConcept(
    id: _str(json, 'id'),
    term: _str(json, 'term'),
    explanation: _str(json, 'explanation'),
    example: json['example'] as String?,
    citations: parseCitations(json['citations']),
  );

  final String id;
  final String term;
  final String explanation;
  final String? example;
  final List<Citation> citations;

  Map<String, Object?> toJson() => {
    'id': id,
    'term': term,
    'explanation': explanation,
    'example': example,
    'citations': [for (final c in citations) c.toJson()],
  };
}

class GlossaryEntry {
  const GlossaryEntry({
    required this.term,
    required this.definition,
    this.originalTerm,
    this.citations = const [],
  });

  factory GlossaryEntry.fromJson(Map<String, Object?> json) => GlossaryEntry(
    term: _str(json, 'term'),
    definition: _str(json, 'definition'),
    originalTerm: json['original_term'] as String?,
    citations: parseCitations(json['citations']),
  );

  final String term;
  final String definition;

  /// The term in the source language when the notes are translated.
  final String? originalTerm;
  final List<Citation> citations;

  Map<String, Object?> toJson() => {
    'term': term,
    'definition': definition,
    'original_term': originalTerm,
    'citations': [for (final c in citations) c.toJson()],
  };
}

class ExamTopic {
  const ExamTopic({
    required this.id,
    required this.topic,
    required this.why,
    this.citations = const [],
  });

  factory ExamTopic.fromJson(Map<String, Object?> json) => ExamTopic(
    id: _str(json, 'id'),
    topic: _str(json, 'topic'),
    why: _str(json, 'why'),
    citations: parseCitations(json['citations']),
  );

  final String id;
  final String topic;
  final String why;
  final List<Citation> citations;

  Map<String, Object?> toJson() => {
    'id': id,
    'topic': topic,
    'why': why,
    'citations': [for (final c in citations) c.toJson()],
  };
}
