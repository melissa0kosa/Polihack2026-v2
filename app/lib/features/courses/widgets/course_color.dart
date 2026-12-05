import 'package:material_ui/material_ui.dart';

/// Parses a `#RRGGBB` course colour; falls back to [fallback] when missing or
/// invalid.
Color courseColor(String? hex, Color fallback) {
  if (hex == null) return fallback;
  final digits = hex.startsWith('#') ? hex.substring(1) : hex;
  if (digits.length != 6) return fallback;
  final value = int.tryParse(digits, radix: 16);
  return value == null ? fallback : Color(0xFF000000 | value);
}
