import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../welcome/brand.dart';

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
        body: navigationShell,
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
          Expanded(child: navigationShell),
        ],
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({required this.extended});

  final bool extended;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // A plain wordmark set in the heading serif, left-aligned with the
    // destinations, instead of a stock icon next to centred text.
    final style = theme.textTheme.headlineSmall?.copyWith(height: 1);
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 24),
      child: extended
          ? SizedBox(
              width: 224,
              child: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Text(Brand.name, style: style),
              ),
            )
          : Text(
              Brand.name[0],
              style: style?.copyWith(color: theme.colorScheme.primary),
              semanticsLabel: Brand.name,
            ),
    );
  }
}
