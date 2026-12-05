import '../../../core/onboarding/subject_matcher.dart';

/// One line about a found course or folder, e.g.
/// "Moodle · ALG-101 · 12 lectures".
String describeMatch(MatchCandidate m) {
  final lectures = switch (m.lectureCount) {
    0 => null,
    1 => '1 lecture',
    final n => '$n lectures',
  };
  return [
    switch (m.source) {
      MatchSource.moodle => 'Moodle',
      MatchSource.folder => 'Folder you already added',
      MatchSource.syncedFolder => 'Teams / OneDrive folder, not added yet',
    },
    if (m.code case final code? when code.isNotEmpty) code,
    ?lectures,
  ].join(' · ');
}
