import '../../../core/planner/activity.dart';
import '../../../core/planner/planner.dart';
import 'plan_format.dart';

/// "Why the plan changed" (#255): one short sentence per kind of change,
/// written from the plan's reason codes (contracts §2.11), so it works offline
/// and without AI. Several changes of one kind become one sentence (e.g. all
/// weak lectures). Unknown codes and broken fields are left out.
List<String> whyPlanChanged(
  List<PlanAdjustment> adjustments, {
  Map<String, String> lectureTitles = const {},
  Map<String, String> courseNames = const {},
  int? thisYear,
}) {
  final byCode = <String, List<PlanAdjustment>>{};
  for (final a in adjustments) {
    (byCode[a.code] ??= []).add(a);
  }
  List<PlanAdjustment> of(String code) => byCode[code] ?? const [];

  String? lecture(PlanAdjustment a) => lectureTitles[a.fields['lecture_id']];
  String? course(PlanAdjustment a) => courseNames[a.fields['course_id']];
  int? weekday(PlanAdjustment a) {
    final i = _weekdayKeys.indexOf('${a.fields['weekday']}');
    return i < 0 ? null : i + 1;
  }

  double? number(Object? v) => v is num ? v.toDouble() : null;
  int? minutes(Object? v) => v is num && v > 0 ? v.round() : null;
  CalendarDate? date(Object? v) {
    if (v is! String) return null;
    try {
      return CalendarDate.parse(v);
    } on FormatException {
      return null;
    }
  }

  String day(CalendarDate d) => formatDate(d, thisYear: thisYear);

  final lines = <String>[];

  // Pace: one factor for learning.
  if (of('pace').map((a) => number(a.fields['factor'])).nonNulls.firstOrNull
      case final f?) {
    if (f > 1.05) {
      lines.add(
        'Learning takes you longer than estimated, so it gets more time.',
      );
    } else if (f < 0.95) {
      lines.add('You learn faster than estimated, so learning gets less time.');
    }
  }

  // Hours set vs. hours studied.
  for (final a in of('hours_mismatch').take(1)) {
    final planned = minutes(a.fields['planned_minutes']);
    final actual = minutes(a.fields['actual_minutes']) ?? 0;
    if (planned != null) {
      lines.add(
        'You planned ${formatMinutes(planned)} a week but study about '
        '${actual == 0 ? 'none' : formatMinutes(actual)}.',
      );
    }
  }

  // Unfinished work, added up.
  final behind = of('behind')
      .map((a) => minutes(a.fields['minutes']))
      .nonNulls
      .fold<int>(0, (s, m) => s + m);
  if (behind > 0) {
    lines.add(
      '${formatMinutes(behind)} left from earlier days, moved to the next ones.',
    );
  }

  final skipped = _days(of('skipped_weekday').map(weekday));
  if (skipped != null) {
    lines.add('You often skip $skipped, so less is planned then.');
  }

  final rest = _days(of('rest_day').map(weekday));
  if (rest != null) lines.add('Nothing on $rest: your rest days.');

  for (final a in of('break_date')) {
    final d = date(a.fields['date']);
    if (d != null) {
      lines.add('Break on ${day(d)}: its work moved to other days.');
    }
  }

  // Other courses sharing the time, one sentence per course.
  final clashes = <String, List<CalendarDate>>{};
  for (final a in of('exam_clash')) {
    final name = course(a);
    final d = date(a.fields['date']);
    if (name != null && d != null) (clashes[name] ??= []).add(d);
  }
  for (final MapEntry(key: name, value: days) in clashes.entries) {
    days.sort();
    lines.add(
      days.length == 1
          ? '$name’s exam is close, so it shares ${day(days.single)}.'
          : '$name’s exam is close, so it shares ${days.length} days.',
    );
  }

  final weak = _list(of('weak_lecture').map(lecture));
  if (weak != null) lines.add('Extra review for $weak.');

  final strong = _list(of('strong_lecture').map(lecture));
  if (strong != null) lines.add('Less review for $strong: you know it well.');

  final dropped = _list(of('dropped').map(lecture));
  if (dropped != null) lines.add('Left out so the rest fits: $dropped.');

  // AI weights, more and less time separately.
  final more = <String>[];
  final less = <String>[];
  for (final a in [...of('ai_weight'), ...of('ai_course_weight')]) {
    final name = a.code == 'ai_weight' ? lecture(a) : course(a);
    final f = number(a.fields['factor']);
    if (name == null || f == null) continue;
    if (f > 1.05) more.add(name);
    if (f < 0.95) less.add(name);
  }
  if (_list(more) case final m?) lines.add('AI suggestion: more time for $m.');
  if (_list(less) case final l?) lines.add('AI suggestion: less time for $l.');

  return lines;
}

const _weekdayKeys = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
const _weekdayPlural = [
  'Mondays',
  'Tuesdays',
  'Wednesdays',
  'Thursdays',
  'Fridays',
  'Saturdays',
  'Sundays',
];

/// "Mondays", "Mondays and Thursdays"; null when empty.
String? _days(Iterable<int?> weekdays) {
  final days = {...weekdays.nonNulls}.toList()..sort();
  return _join([for (final d in days) _weekdayPlural[d - 1]]);
}

/// Up to three names, then "and N more"; null when empty.
String? _list(Iterable<String?> names) {
  final unique = {...names.nonNulls}.toList();
  if (unique.length <= 3) return _join(unique);
  return '${unique.take(3).join(', ')} and ${unique.length - 3} more';
}

String? _join(List<String> items) => switch (items) {
  [] => null,
  [final one] => one,
  _ => '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}',
};
