import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/planner/activity.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/core/planner/shared_days.dart';

/// Plans that overlap share each day (contracts §2.11, v10, issue #179 / #264).
void main() {
  final monday = CalendarDate(2026, 12, 7);

  SharedPlan exam(
    String id,
    int examInDays, {
    int need = 600,
    double hours = 2,
    String? name,
    double weight = 1.0,
  }) => SharedPlan(
    planId: 'p$id',
    courseId: 'c$id',
    courseName: name ?? id,
    examDate: monday.addDays(examInDays),
    windowEnd: monday.addDays(examInDays - 1),
    hours: WeeklyHours.everyDay(hours),
    neededMinutes: need,
    weight: weight,
  );

  int sum(Map<CalendarDate, int>? m) =>
      m?.values.fold<int>(0, (a, b) => a + b) ?? 0;

  test('one plan: nothing is shared', () {
    final r = shareDays(today: monday, plans: [exam('a', 10)]);
    expect(r.minutes, isEmpty);
    expect(r.clashes, isEmpty);
  });

  test('two plans never split more than the day', () {
    final r = shareDays(
      today: monday,
      plans: [exam('a', 10, need: 900), exam('b', 20, need: 900)],
    );
    for (var i = 0; i < 9; i++) {
      final d = monday.addDays(i);
      expect(
        (r.minutes['pa']?[d] ?? 0) + (r.minutes['pb']?[d] ?? 0),
        lessThanOrEqualTo(120),
        reason: '$d',
      );
    }
  });

  test('both get a block every day while they have work (interleave)', () {
    final r = shareDays(
      today: monday,
      plans: [exam('a', 10, need: 2000), exam('b', 30, need: 300)],
      sessionMinutes: 45,
    );
    var bLeft = 300;
    for (var i = 0; i < 9; i++) {
      final d = monday.addDays(i);
      final b = r.minutes['pb']?[d] ?? 0;
      // A full block while more than one block of work is left; then what is left.
      if (bLeft > 0) expect(b, greaterThanOrEqualTo(bLeft < 45 ? bLeft : 45));
      bLeft -= b;
      expect(r.minutes['pa']?[d] ?? 120, greaterThan(0), reason: '$d');
    }
  });

  test('the more urgent plan gets the larger share', () {
    final r = shareDays(
      today: monday,
      plans: [exam('soon', 5, need: 500), exam('later', 30, need: 500)],
    );
    expect(
      r.minutes['psoon']![monday],
      greaterThan(r.minutes['plater']![monday]!),
    );
  });

  test('the last study day before an exam goes at least 70% to it', () {
    final r = shareDays(
      today: monday,
      plans: [exam('a', 5, need: 2000), exam('b', 6, need: 5000)],
    );
    final eveA = monday.addDays(4);
    expect(r.minutes['pa']![eveA], greaterThanOrEqualTo(84)); // 70% of 120
  });

  test('a course weight multiplies the rate', () {
    final plain = shareDays(
      today: monday,
      plans: [exam('a', 20, need: 800), exam('b', 20, need: 800)],
    );
    final weighted = shareDays(
      today: monday,
      plans: [exam('a', 20, need: 800, weight: 2.0), exam('b', 20, need: 800)],
    );
    expect(
      weighted.minutes['pa']![monday],
      greaterThan(plain.minutes['pa']![monday]!),
    );
  });

  test('ties: earlier end, then name ignoring case', () {
    final r = shareDays(
      today: monday,
      plans: [
        exam('x', 10, need: 1000, name: 'beta'),
        exam('y', 10, need: 1000, name: 'Alpha'),
      ],
    );
    // Same rate: the odd rounding minute goes to the first in tie order.
    final d = monday;
    expect(r.minutes['py']![d]! >= r.minutes['px']![d]!, isTrue);
  });

  test('a plan whose work is done stops taking time', () {
    final r = shareDays(
      today: monday,
      plans: [exam('small', 20, need: 100), exam('big', 20, need: 5000)],
    );
    expect(sum(r.minutes['psmall']), 100);
    // After its work is done the big plan has the days to itself (no override).
    expect(r.minutes['pbig']?[monday.addDays(10)], isNull);
  });

  test('exam_clash codes say who took how much of which date', () {
    final r = shareDays(
      today: monday,
      plans: [exam('a', 3, need: 1000), exam('b', 3, need: 1000)],
    );
    final codes = r.clashes['pa']!;
    expect(codes, isNotEmpty);
    expect(codes.first.code, 'exam_clash');
    expect(codes.first.fields['course_id'], 'cb');
    expect(codes.first.fields['date'], '$monday');
    expect(
      codes.first,
      PlanAdjustment.examClash('cb', '$monday', r.minutes['pb']![monday]!),
    );
  });

  test('break dates are not shared (the planner leaves them empty)', () {
    final r = shareDays(
      today: monday,
      plans: [exam('a', 10, need: 900), exam('b', 10, need: 900)],
      breakDates: {monday.addDays(1)},
    );
    expect(r.minutes['pa']![monday.addDays(1)], isNull);
  });
}
