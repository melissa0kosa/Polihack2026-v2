import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'router.dart';
import 'theme.dart';
import 'theme_mode.dart';

/// Root widget: theme and router.
class StudyApp extends ConsumerStatefulWidget {
  const StudyApp({super.key, this.initialLocation = '/courses'});

  /// Start route; tests use it to open a specific section.
  final String initialLocation;

  @override
  ConsumerState<StudyApp> createState() => _StudyAppState();
}

class _StudyAppState extends ConsumerState<StudyApp> {
  late final GoRouter _router = createRouter(
    initialLocation: widget.initialLocation,
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Study App',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ref.watch(themeModeProvider),
      routerConfig: _router,
    );
  }
}
