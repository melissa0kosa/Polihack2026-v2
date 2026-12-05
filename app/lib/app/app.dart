import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/welcome/brand.dart';
import '../features/welcome/data/auth_gate.dart';
import '../features/welcome/start_screen.dart';
import '../features/welcome/welcome_screen.dart';
import 'router.dart';
import 'theme.dart';
import 'theme_mode.dart';

/// Root widget: theme and router.
class StudyApp extends ConsumerStatefulWidget {
  const StudyApp({
    super.key,
    this.initialLocation = '/today',
    this.showStartScreen = false,
  });

  /// Start route; tests use it to open a specific section.
  final String initialLocation;

  /// Shows the start screen (logo, name, slogan) for a moment at launch.
  final bool showStartScreen;

  /// How long the start screen stays at least.
  static const startScreenTime = Duration(milliseconds: 1400);

  @override
  ConsumerState<StudyApp> createState() => _StudyAppState();
}

class _StudyAppState extends ConsumerState<StudyApp> {
  /// Asks the router to check [_gate] again.
  final _refresh = ValueNotifier(0);
  late bool _starting = widget.showStartScreen;
  Timer? _startTimer;

  /// Where to go once the app may open: the address asked for at launch.
  late String _target = _isGateScreen(widget.initialLocation)
      ? '/today'
      : widget.initialLocation;

  late final GoRouter _router = createRouter(
    initialLocation: widget.initialLocation,
    gate: _gate,
    refresh: _refresh,
  );

  static bool _isGateScreen(String location) =>
      location == StartScreen.path || location == WelcomeScreen.path;

  @override
  void initState() {
    super.initState();
    if (_starting) {
      // Counted from the first frame on screen, so a slow start still
      // shows the start screen for the whole time.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _startTimer = Timer(StudyApp.startScreenTime, () {
          _starting = false;
          _refresh.value++;
        });
      });
    }
    // An account is required: signing in or out moves between the app and
    // the welcome screen.
    ref.listenManual(authGateProvider, (_, _) => _refresh.value++);
  }

  /// The start screen while loading, the welcome screen until signed in,
  /// then the app.
  String? _gate(String location) {
    final gate = ref.read(authGateProvider);
    String? goTo(String path) => location == path ? null : path;
    if (_starting || gate == AuthGate.checking) {
      return goTo(StartScreen.path);
    }
    if (gate != AuthGate.open) return goTo(WelcomeScreen.path);
    if (_isGateScreen(location)) {
      final target = _target;
      _target = '/today';
      return target;
    }
    return null;
  }

  @override
  void dispose() {
    _startTimer?.cancel();
    _router.dispose();
    _refresh.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(userPrefsProvider);
    return MaterialApp.router(
      title: Brand.name,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(Brightness.light, prefs: prefs),
      darkTheme: AppTheme.build(Brightness.dark, prefs: prefs),
      themeMode: ref.watch(themeModeProvider),
      routerConfig: _router,
      // Text size and "Reduce motion" from Settings, on top of the system's.
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(
              media.textScaler.scale(1) * prefs.textSize.scale,
            ),
            disableAnimations: media.disableAnimations || prefs.reduceMotion,
          ),
          child: child!,
        );
      },
    );
  }
}
