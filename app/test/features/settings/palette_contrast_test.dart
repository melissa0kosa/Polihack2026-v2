import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';

/// WCAG 2.x contrast ratio of two opaque colours.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  for (final (name, p) in [
    ('light', AppPalette.light),
    ('dark', AppPalette.dark),
  ]) {
    group('$name palette', () {
      for (final (colour, strong, soft) in [
        ('spark', p.spark, p.sparkSoft),
        ('done', p.done, p.doneSoft),
      ]) {
        test('$colour reads as text (4.5:1) on every surface', () {
          final backgrounds = {
            'background': p.background,
            'surface': p.surface,
            'raised': p.raised,
            '${colour}Soft': soft,
          };
          for (final MapEntry(:key, :value) in backgrounds.entries) {
            expect(
              contrast(strong, value),
              greaterThanOrEqualTo(4.5),
              reason: '$colour on $key',
            );
          }
        });

        test('ink and subtle text stay readable on the $colour tint', () {
          expect(contrast(p.ink, soft), greaterThanOrEqualTo(7));
          expect(contrast(p.subtle, soft), greaterThanOrEqualTo(4.5));
        });

        test('the $colour tint is quiet, close to the cards', () {
          expect(contrast(soft, p.raised), lessThan(1.3));
        });
      }

      test('text on a solid spark fill', () {
        expect(contrast(p.onSpark, p.spark), greaterThanOrEqualTo(4.5));
      });

      test('spark and done are clearly different hues', () {
        final hs = HSVColor.fromColor(p.spark).hue;
        final hd = HSVColor.fromColor(p.done).hue;
        expect((hs - hd).abs(), greaterThan(90));
      });
    });
  }

  test('each theme has its own tuning', () {
    expect(AppPalette.light.spark, isNot(AppPalette.dark.spark));
    expect(AppPalette.light.done, isNot(AppPalette.dark.done));
  });
}
