import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/features/study_plan/widgets/plan_calendar.dart';

void main() {
  test('each phase has its own colour, in light and dark', () {
    for (final c in [PhaseColors.light, PhaseColors.dark]) {
      final colors = {c.learn, c.review, c.finalPhase};
      expect(colors, hasLength(3));
      expect(c.forPhase('learn'), c.learn);
      expect(c.forPhase('review'), c.review);
      expect(c.forPhase('final'), c.finalPhase);
      expect(c.forPhase('other'), isNull);
    }
  });
}
