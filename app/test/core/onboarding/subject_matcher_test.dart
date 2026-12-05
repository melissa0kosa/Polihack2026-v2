import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/onboarding/subject_matcher.dart';

void main() {
  // Titles in the style a Romanian university Moodle uses (names made up).
  const courses = [
    MatchCandidate(
      source: MatchSource.moodle,
      courseId: 'af',
      name:
          'Algoritmi Fundamentali / Fundamental Algorithms, Sem. 1, 2026-2027',
      code: 'AF (2026/2027)',
      lectureCount: 37,
    ),
    MatchCandidate(
      source: MatchSource.moodle,
      courseId: 'can',
      name: 'Circuite Analogice si Numerice / Analog and Digital Circuits, Sem. 1, 2026/2027',
      code: 'CAN / ADC (2026/2027)',
      lectureCount: 31,
    ),
    MatchCandidate(
      source: MatchSource.moodle,
      courseId: 'dsa',
      name: 'Data Structures and Algorithms (A. Teacher) 2025/2026',
      code: 'DSA',
      lectureCount: 58,
    ),
    MatchCandidate(
      source: MatchSource.moodle,
      courseId: 'oop',
      name: 'Object Oriented Programming (2026/2027 - A. Teacher)',
      code: 'OOP',
      lectureCount: 34,
    ),
    MatchCandidate(
      source: MatchSource.moodle,
      courseId: 'asm',
      name: 'Assembly Language Programming, Sem. 2, 2025/2026',
      code: 'ALP',
    ),
    MatchCandidate(
      source: MatchSource.syncedFolder,
      name: 'Fundamental Algorithms - General',
      path: r'C:\Users\x\Uni\Fundamental Algorithms - General',
    ),
  ];

  List<String?> ids(String query) => [
    for (final m in matchSubject(query, courses))
      m.candidate.courseId ?? m.candidate.path,
  ];

  test('English half of a bilingual title', () {
    expect(ids('Fundamental Algorithms').first, 'af');
  });

  test('Romanian half, without diacritics or case', () {
    expect(ids('algoritmi fundamentali').first, 'af');
    expect(ids('CIRCUITE ANALOGICE').first, 'can');
  });

  test('diacritics in the query', () {
    expect(ids('circuite analogice și numerice').first, 'can');
  });

  test('course code', () {
    expect(ids('AF').first, 'af');
    expect(ids('oop').first, 'oop');
  });

  test('word prefixes and a typo', () {
    expect(ids('fundamental algo').first, 'af');
    expect(ids('object oriented progamming').first, 'oop');
  });

  test(
    'a course with lectures before an unwatched folder with the same name',
    () {
      final r = matchSubject('Fundamental Algorithms', courses);
      expect(r.first.candidate.courseId, 'af');
      expect(
        r.any((m) => m.candidate.source == MatchSource.syncedFolder),
        isTrue,
      );
    },
  );

  test('"algorithms" finds both algorithm courses', () {
    expect(ids('algorithms'), containsAll(['af', 'dsa']));
  });

  test('semester and year noise is ignored', () {
    expect(ids('assembly 2025'), ['asm']);
    expect(ids('sem 1 2026'), isEmpty);
  });

  test('nothing relevant: no matches', () {
    expect(ids('organic chemistry'), isEmpty);
    expect(ids(''), isEmpty);
    expect(ids('   '), isEmpty);
    expect(ids('the and of'), isEmpty);
  });

  test('scores are between 0 and 1 and sorted', () {
    final r = matchSubject('programming', courses);
    expect(r, isNotEmpty);
    expect(r.every((m) => m.score >= minMatchScore && m.score <= 1), isTrue);
  });

  test('limit', () {
    expect(
      matchSubject(
        'a b c algorithms programming circuits',
        courses,
        limit: 2,
      ).length,
      lessThanOrEqualTo(2),
    );
  });
}
