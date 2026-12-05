import 'package:go_router/go_router.dart';

import '../features/settings/settings_screen.dart';
import '../features/shell/app_shell.dart';
import '../features/shell/not_found_screen.dart';
import '../features/shell/placeholder_screen.dart';
import 'routes.dart';

/// Builds the app router. Each sidebar section is a branch with its own
/// navigation stack, so switching sections keeps where you were.
///
/// Feature issues replace the placeholder builders and add sub-routes, e.g.
/// `/courses/:courseId/lectures/:lectureId` (#8, #9).
GoRouter createRouter({String initialLocation = '/courses'}) {
  return GoRouter(
    initialLocation: initialLocation,
    errorBuilder: (context, state) => const NotFoundScreen(),
    routes: [
      GoRoute(path: '/', redirect: (_, _) => '/courses'),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(navigationShell: shell),
        branches: [
          for (final destination in appDestinations)
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: destination.path,
                  builder: (context, state) => destination.path == '/settings'
                      ? const SettingsScreen()
                      : PlaceholderScreen(destination: destination),
                ),
              ],
            ),
        ],
      ),
    ],
  );
}
