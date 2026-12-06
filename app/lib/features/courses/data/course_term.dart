import '../../../core/models/course.dart';

/// When a course is taught, read from its name and code: the school year
/// ("2026/2027", "2026-2027", or "fall 2025") and, when it says, the
/// semester ("Sem. 1", "fall", "spring"). Courses store neither.
class CourseTerm {
  const CourseTerm({required this.startYear, this.semester});

  /// The school year's first calendar year: 2026 for 2026/2027.
  final int startYear;

  /// 1 or 2; null when the name doesn't say.
  final int? semester;

  String get year => '$startYear/${startYear + 1}';

  static final _range = RegExp(r'\b(20\d\d)\s*[/-]\s*(20\d\d)\b');
  static final _sem = RegExp(
    r'\bsem(?:ester|\.)?\s*(1|2|I{1,2})\b',
    caseSensitive: false,
  );
  static final _fall = RegExp(
    r'\b(?:fall|autumn|toamna)\s+(20\d\d)\b',
    caseSensitive: false,
  );
  static final _spring = RegExp(
    r'\b(?:spring|primavara)\s+(20\d\d)\b',
    caseSensitive: false,
  );

  /// The term of [course], or null when neither its name nor its code has a
  /// school year.
  static CourseTerm? of(Course course) =>
      parse('${course.name} ${course.code ?? ''}');

  static CourseTerm? parse(String text) {
    int? semester;
    if (_sem.firstMatch(text) case final m?) {
      semester = switch (m.group(1)!.toUpperCase()) {
        '1' || 'I' => 1,
        _ => 2,
      };
    }
    if (_range.firstMatch(text) case final m?) {
      final a = int.parse(m.group(1)!);
      final b = int.parse(m.group(2)!);
      if (b == a + 1) {
        // "fall"/"spring" also say the semester when "Sem." doesn't.
        semester ??= _fall.hasMatch(text)
            ? 1
            : _spring.hasMatch(text)
            ? 2
            : null;
        return CourseTerm(startYear: a, semester: semester);
      }
    }
    if (_fall.firstMatch(text) case final m?) {
      return CourseTerm(startYear: int.parse(m.group(1)!), semester: 1);
    }
    if (_spring.firstMatch(text) case final m?) {
      return CourseTerm(startYear: int.parse(m.group(1)!) - 1, semester: 2);
    }
    return null;
  }
}

/// A choice in the Courses semester filter.
sealed class TermFilter {
  const TermFilter();

  bool matches(Course course);
  String get label;
}

/// Every course.
class AllTerms extends TermFilter {
  const AllTerms();

  @override
  bool matches(Course course) => true;

  @override
  String get label => 'All semesters';

  @override
  bool operator ==(Object other) => other is AllTerms;

  @override
  int get hashCode => 0;
}

/// A school year, and a semester of it when [semester] is set.
class YearTerm extends TermFilter {
  const YearTerm(this.startYear, [this.semester]);

  final int startYear;
  final int? semester;

  @override
  bool matches(Course course) {
    final t = CourseTerm.of(course);
    if (t == null || t.startYear != startYear) return false;
    return semester == null || t.semester == semester;
  }

  @override
  String get label {
    final year = '$startYear/${startYear + 1}';
    return semester == null ? year : '$year · Semester $semester';
  }

  @override
  bool operator ==(Object other) =>
      other is YearTerm &&
      other.startYear == startYear &&
      other.semester == semester;

  @override
  int get hashCode => Object.hash(startYear, semester);
}

/// Courses with no school year in their name.
class OtherTerms extends TermFilter {
  const OtherTerms();

  @override
  bool matches(Course course) => CourseTerm.of(course) == null;

  @override
  String get label => 'No semester';

  @override
  bool operator ==(Object other) => other is OtherTerms;

  @override
  int get hashCode => 1;
}

/// The filter choices for [courses]: all, then each school year (newest
/// first) followed by its semesters, then courses with no year.
List<TermFilter> termFilters(List<Course> courses) {
  final years = <int, Set<int>>{};
  var other = false;
  for (final c in courses) {
    final t = CourseTerm.of(c);
    if (t == null) {
      other = true;
      continue;
    }
    final sems = years.putIfAbsent(t.startYear, () => {});
    if (t.semester != null) sems.add(t.semester!);
  }
  return [
    const AllTerms(),
    for (final y in years.keys.toList()..sort((a, b) => b - a)) ...[
      YearTerm(y),
      for (final s in years[y]!.toList()..sort()) YearTerm(y, s),
    ],
    if (other) const OtherTerms(),
  ];
}
