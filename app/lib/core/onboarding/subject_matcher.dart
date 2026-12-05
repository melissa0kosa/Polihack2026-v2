import 'dart:math';

/// Where a match came from.
enum MatchSource {
  /// A Moodle course the app already imported.
  moodle,

  /// A folder the app already watches.
  folder,

  /// A Teams / SharePoint folder that OneDrive syncs to this PC but the app does not watch yet.
  syncedFolder,
}

/// Something the student's subject can match.
class MatchCandidate {
  const MatchCandidate({
    required this.source,
    required this.name,
    this.courseId,
    this.code,
    this.path,
    this.lectureCount = 0,
  });

  final MatchSource source;
  final String name;

  /// The app course, for [MatchSource.moodle] and [MatchSource.folder].
  final String? courseId;

  /// Course code / short name, e.g. "AF (2026/2027)".
  final String? code;

  /// Local folder, for folder sources.
  final String? path;
  final int lectureCount;
}

class CourseMatch {
  const CourseMatch(this.candidate, this.score);

  final MatchCandidate candidate;

  /// 0.0–1.0, higher is better.
  final double score;

  @override
  String toString() =>
      '${candidate.name} (${candidate.source.name}, ${score.toStringAsFixed(2)})';
}

/// Below this, a candidate is not shown.
const minMatchScore = 0.45;

/// Ranks [candidates] for what the student typed (issue #95). Pure and deterministic.
///
/// Handles bilingual titles ("Algoritmi Fundamentali / Fundamental Algorithms"), diacritics,
/// course codes ("AF"), word prefixes ("algo"), and ignores semester and year noise.
/// Among equally good matches, courses with lectures come first, then imported courses before
/// unwatched folders.
List<CourseMatch> matchSubject(
  String query,
  Iterable<MatchCandidate> candidates, {
  int limit = 5,
}) {
  final q = _words(query);
  if (q.isEmpty) return const [];
  final queries = _wordVariants(q);
  final matches = <CourseMatch>[];
  for (final c in candidates) {
    var best = 0.0;
    for (final variant in _variants(c.name)) {
      for (final n in _wordVariants(_words(variant))) {
        for (final qv in queries) {
          best = max(best, _score(qv, n));
        }
      }
    }
    final code = _codeOf(c.code);
    if (code != null && q.length == 1 && q.single == code) {
      best = max(best, 0.95);
    }
    if (best >= minMatchScore) matches.add(CourseMatch(c, best));
  }
  int bucket(CourseMatch m) => (m.score * 20).round(); // steps of 0.05
  matches.sort((a, b) {
    final byScore = bucket(b).compareTo(bucket(a));
    if (byScore != 0) return byScore;
    final hasA = a.candidate.lectureCount > 0 ? 1 : 0;
    final hasB = b.candidate.lectureCount > 0 ? 1 : 0;
    if (hasA != hasB) return hasB.compareTo(hasA);
    final bySource = a.candidate.source.index.compareTo(
      b.candidate.source.index,
    );
    if (bySource != 0) return bySource;
    final exact = b.score.compareTo(a.score);
    return exact != 0 ? exact : a.candidate.name.compareTo(b.candidate.name);
  });
  return matches.take(limit).toList();
}

/// How well the query words are covered by the name words (each query word counts once:
/// 1.0 for the same word, 0.85 for a prefix of 3+ letters, 0.6 for a close spelling).
/// Mixed with how much of the name the query covers, so "algorithms" ranks "Algorithms"
/// above "Algorithms and Complexity Theory Lab".
double _score(List<String> query, List<String> name) {
  if (name.isEmpty) return 0;
  var covered = 0.0;
  final used = <int>{};
  for (final w in query) {
    var best = 0.0;
    var bestIndex = -1;
    for (var i = 0; i < name.length; i++) {
      if (used.contains(i)) continue;
      final n = name[i];
      final s = n == w
          ? 1.0
          : (w.length >= 3 && n.startsWith(w))
          ? 0.85
          : (w.length >= 5 && _closeEnough(w, n))
          ? 0.6
          : 0.0;
      if (s > best) {
        best = s;
        bestIndex = i;
      }
    }
    if (bestIndex >= 0) used.add(bestIndex);
    covered += best;
  }
  final recall = covered / query.length;
  final precision = used.length / name.length;
  return recall * (0.8 + 0.2 * precision);
}

/// One letter different, added or missing ("algoritms").
bool _closeEnough(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  var i = 0, j = 0, edits = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      i++;
      j++;
      continue;
    }
    if (++edits > 1) return false;
    if (a.length > b.length) {
      i++;
    } else if (b.length > a.length) {
      j++;
    } else {
      i++;
      j++;
    }
  }
  return edits + (a.length - i) + (b.length - j) <= 1;
}

/// The name, and each side of a bilingual "Romanian / English" title.
List<String> _variants(String name) => [
  name,
  ...name.split(RegExp(r'\s/\s|\s\|\s')).where((p) => p.trim().isNotEmpty),
];

/// The words as they are, plus (issue #151):
/// - written together: "data bases" → "databases", and each neighbouring pair joined, so
///   "Data Bases" also matches "databases";
/// - each Romanian / English subject name from [_aliases] translated, so "baze de date"
///   matches "Databases" and "computer networks" matches "Rețele de calculatoare".
List<List<String>> _wordVariants(List<String> words) {
  final out = <List<String>>[words];
  if (words.length >= 2) {
    out.add([words.join()]);
    for (var i = 0; i + 1 < words.length; i++) {
      out.add([
        ...words.sublist(0, i),
        words[i] + words[i + 1],
        ...words.sublist(i + 2),
      ]);
    }
  }
  for (final pair in _aliasWords) {
    for (final (from, to) in [(pair.$1, pair.$2), (pair.$2, pair.$1)]) {
      final at = _indexOfRun(words, from);
      if (at < 0) continue;
      out.add([
        ...words.sublist(0, at),
        ...to,
        ...words.sublist(at + from.length),
      ]);
    }
  }
  return out;
}

/// Where [run] starts as consecutive words in [words], or -1.
int _indexOfRun(List<String> words, List<String> run) {
  if (run.isEmpty) return -1;
  for (var i = 0; i + run.length <= words.length; i++) {
    var ok = true;
    for (var j = 0; j < run.length && ok; j++) {
      ok = words[i + j] == run[j];
    }
    if (ok) return i;
  }
  return -1;
}

/// Common subjects in Romanian and English (computer science / engineering faculties), and
/// their usual abbreviations. Each pair works both ways.
const _aliases = [
  ('baze de date', 'databases'),
  ('rețele de calculatoare', 'computer networks'),
  ('probabilități și statistică', 'probability and statistics'),
  ('sisteme de operare', 'operating systems'),
  ('programare orientată pe obiecte', 'object oriented programming'),
  ('structuri de date și algoritmi', 'data structures and algorithms'),
  ('algoritmi fundamentali', 'fundamental algorithms'),
  ('programarea calculatoarelor', 'computer programming'),
  ('limbaj de asamblare', 'assembly language'),
  ('circuite analogice și numerice', 'analog and digital circuits'),
  ('proiectarea sistemelor digitale', 'digital system design'),
  ('arhitectura calculatoarelor', 'computer architecture'),
  ('matematici speciale', 'special mathematics'),
  ('analiză matematică', 'mathematical analysis'),
  ('algebră liniară', 'linear algebra'),
  ('fizică', 'physics'),
  ('inteligență artificială', 'artificial intelligence'),
  ('ingineria programării', 'software engineering'),
  ('grafică pe calculator', 'computer graphics'),
  ('electronică', 'electronics'),
  // Abbreviations used in team names ("DB CS year 2", "OOP_2026_2027").
  ('db', 'databases'),
  ('bd', 'baze de date'),
  ('oop', 'object oriented programming'),
  ('poo', 'programare orientată pe obiecte'),
  ('dsa', 'data structures and algorithms'),
  ('sda', 'structuri de date și algoritmi'),
  ('os', 'operating systems'),
  ('so', 'sisteme de operare'),
  ('ai', 'artificial intelligence'),
  ('ia', 'inteligență artificială'),
];

final _aliasWords = [for (final (ro, en) in _aliases) (_words(ro), _words(en))];

/// "AF (2026/2027)" → "af".
String? _codeOf(String? code) {
  if (code == null) return null;
  final first = _words(code);
  return first.isEmpty ? null : first.first;
}

const _noise = {
  // English
  'the',
  'and',
  'of',
  'to',
  'in',
  'for',
  'a',
  'an',
  'course',
  'courses',
  'class',
  'lecture',
  'lectures',
  'sem',
  'semester',
  'fall',
  'spring',
  'winter',
  'summer',
  'year',
  'files', 'general', 'documents', 'shared',
  // Romanian
  'si',
  'de',
  'la',
  'cu',
  'pentru',
  'curs',
  'cursul',
  'cursuri',
  'semestrul',
  'anul',
  'dep',
};

/// Lowercase words without diacritics, numbers, years and filler words.
List<String> _words(String text) => _fold(text.toLowerCase())
    .split(RegExp(r'[^a-z0-9]+'))
    .where(
      (w) =>
          w.isNotEmpty && !_noise.contains(w) && !RegExp(r'^\d+$').hasMatch(w),
    )
    .toList();

String _fold(String s) {
  const from = 'ăâîșşțţáàäãåéèëêíìïóòöôõúùüûçñ';
  const to = 'aaissttaaaaaeeeeiiiooooouuuucn';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString();
}
