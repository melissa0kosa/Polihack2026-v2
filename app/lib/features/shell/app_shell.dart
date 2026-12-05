import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import 'top_bar.dart';

/// Window widths where the navigation changes.
abstract final class ShellBreakpoints {
  /// Below this: bottom navigation bar (narrow window, later phones).
  static const double rail = 640;

  /// From this: sidebar with labels next to the icons.
  static const double extended = 1100;
}

/// Main window layout: navigation plus the current section.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  void _select(int index) {
    // Tapping the current section again goes back to its first page.
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final index = navigationShell.currentIndex;

    if (width < ShellBreakpoints.rail) {
      return Scaffold(
        body: _withTopBar(navigationShell),
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: _select,
          destinations: [
            for (final d in appDestinations)
              NavigationDestination(
                icon: Icon(d.icon),
                selectedIcon: Icon(d.selectedIcon),
                label: d.label,
              ),
          ],
        ),
      );
    }

    final extended = width >= ShellBreakpoints.extended;
    return Scaffold(
      body: Row(
        children: [
          SafeArea(
            // Scrolls when the window is too short for every destination.
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: NavigationRail(
                      selectedIndex: index,
                      onDestinationSelected: _select,
                      extended: extended,
                      labelType: extended
                          ? NavigationRailLabelType.none
                          : NavigationRailLabelType.all,
                      leading: _Brand(extended: extended),
                      destinations: [
                        for (final d in appDestinations)
                          NavigationRailDestination(
                            icon: Icon(d.icon),
                            selectedIcon: Icon(d.selectedIcon),
                            label: Text(d.label),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const VerticalDivider(width: 1, thickness: 1),
          Expanded(child: _withTopBar(navigationShell)),
        ],
      ),
    );
  }
}

Widget _withTopBar(Widget section) => Column(
  children: [
    const StudyTopBar(),
    Expanded(child: section),
  ],
);

class _Brand extends StatelessWidget {
  const _Brand({required this.extended});

  final bool extended;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = Icon(Icons.auto_stories, color: scheme.primary, size: 28);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: extended
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                const SizedBox(width: 12),
                Text(
                  'Study App',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ],
            )
          : icon,
    );
  }
}
