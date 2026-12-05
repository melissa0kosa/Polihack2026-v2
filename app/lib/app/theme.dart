import 'package:material_ui/material_ui.dart';

/// Material 3 light and dark themes shared by every screen.
abstract final class AppTheme {
  static const _seed = Color(0xFF3F51B5);

  static final ThemeData light = ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: _seed),
  );

  static final ThemeData dark = ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.dark,
    ),
  );
}
