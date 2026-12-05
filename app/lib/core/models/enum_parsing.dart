import 'package:flutter/foundation.dart';

/// Parses a contract enum string. Unknown values fall back to [fallback] and
/// log a warning (contracts §1: handle unknown values gracefully).
T parseEnum<T extends Enum>(List<T> values, Object? raw, T fallback) {
  for (final value in values) {
    if (value.name == raw) return value;
  }
  debugPrint('Unknown ${T.toString()} value "$raw", using ${fallback.name}');
  return fallback;
}
