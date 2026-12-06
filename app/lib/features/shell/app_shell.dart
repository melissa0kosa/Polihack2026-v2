import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme.dart';
import '../welcome/brand.dart';
import 'profile_button.dart';

/// Window widths where the navigation changes.
abstract final class ShellBreakpoints {
  /// Below this: bottom navigation bar (narrow window, later phones).
  static const double rail = 640;

  /// From this: sidebar with labels next to the icons.
  static const double extended = 1100;
}

/// Sections reached from the profile menu instead of the sidebar. They come
/// last in [appDestinations], so the sidebar's indexes still match.
const sidebarHidden = {'/settings'};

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
    final sidebar = [
      for (final d in appDestinations)
        if (!sidebarHidden.contains(d.path)) d,
    ];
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
                      // Nothing highlighted on a page from the profile menu.
                      selectedIndex: index < sidebar.length ? index : null,
                      onDestinationSelected: _select,
                      extended: extended,
                      labelType: extended
                          ? NavigationRailLabelType.none
                          : NavigationRailLabelType.all,
                      leading: _Brand(extended: extended),
                      trailing: ProfileButton(extended: extended),
                      trailingAtBottom: true,
                      destinations: [
                        for (final d in sidebar)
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
    // The Sparq mark with the Fredoka wordmark (#219, #297), left-aligned with
    // the destinations; only the mark when the rail is narrow. Read once as
    // "Sparq".
    return Semantics(
      label: Brand.name,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 24),
        child: extended
            ? SizedBox(
                width: 224,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Row(
                    children: [
                      const BrandLogo(size: 34),
                      const SizedBox(width: 10),
                      // A logo: it keeps its size when the reading text
                      // is larger, and shrinks rather than overflow.
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            Brand.name,
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              fontFamily: Brand.font,
                              fontSize: 28,
                              fontWeight: FontWeight.w500,
                              fontVariations: const [FontVariation.weight(500)],
                              height: 1,
                              color: AppPalette.of(context).ink,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : const BrandLogo(size: 36),
      ),
    );
  }
}
