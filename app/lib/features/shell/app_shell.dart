import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme.dart';
import '../welcome/brand.dart';
import 'profile_button.dart';

/// Window widths where the navigation panel changes (#362).
abstract final class ShellBreakpoints {
  /// From this: destinations show their label next to the icon.
  static const double labels = 640;

  /// From this: the Sparq wordmark next to the mark.
  static const double wordmark = 1100;

  /// Below this: no brand in the panel, so the destinations fit.
  static const double brand = 420;
}

/// Sections reached from the profile menu instead of the panel. They come
/// last in [appDestinations], so the panel's indexes still match.
const sidebarHidden = {'/settings'};

/// Main window layout: the current section, with a floating navigation panel
/// at the bottom of the window (#362).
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
    final destinations = [
      for (final d in appDestinations)
        if (!sidebarHidden.contains(d.path)) d,
    ];
    return Scaffold(
      // The page ends above the panel's strip, so no content is ever hidden
      // behind it; the panel floats in that strip with space around it.
      body: navigationShell,
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
          child: Center(
            heightFactor: 1,
            // The narrowest windows: the panel shrinks rather than overflow.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: FloatingNavPanel(
                destinations: destinations,
                // Nothing highlighted on a page from the profile menu.
                selectedIndex: index < destinations.length ? index : null,
                onSelected: _select,
                showLabels: width >= ShellBreakpoints.labels,
                showBrand: width >= ShellBreakpoints.brand,
                showWordmark: width >= ShellBreakpoints.wordmark,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The floating navigation: brand, the sections and the profile button in a
/// rounded, raised bar.
class FloatingNavPanel extends StatelessWidget {
  const FloatingNavPanel({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.showLabels,
    required this.showBrand,
    required this.showWordmark,
  });

  final List<AppDestination> destinations;
  final int? selectedIndex;
  final ValueChanged<int> onSelected;
  final bool showLabels;
  final bool showBrand;
  final bool showWordmark;

  /// The panel's height, without its outer margin.
  static const height = 64.0;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Navigation',
      child: Material(
        color: p.raised,
        elevation: 10,
        shadowColor: Colors.black.withValues(alpha: 0.28),
        surfaceTintColor: Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: p.border)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showBrand) ...[
                  _Brand(wordmark: showWordmark),
                  _Separator(color: p.border),
                ],
                for (final (i, d) in destinations.indexed)
                  _NavItem(
                    destination: d,
                    selected: i == selectedIndex,
                    showLabel: showLabels,
                    onTap: () => onSelected(i),
                  ),
                _Separator(color: p.border),
                const ProfileButton(extended: false, padding: EdgeInsets.zero),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One section in the panel: icon (and label on wide windows) in a pill that
/// fills with the accent when selected.
class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.showLabel,
    required this.onTap,
  });

  final AppDestination destination;
  final bool selected;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    // The active tab: an amber tint and icon; its label keeps the accent.
    final color = selected ? p.accent : p.subtle;
    final item = Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: selected ? p.sparkSoft : Colors.transparent,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: AnimatedPadding(
              duration: const Duration(milliseconds: 150),
              padding: EdgeInsets.symmetric(
                horizontal: showLabel ? 16 : 12,
                vertical: 10,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? destination.selectedIcon : destination.icon,
                    color: selected ? p.spark : color,
                    size: 22,
                  ),
                  if (showLabel) ...[
                    const SizedBox(width: 8),
                    Text(
                      destination.label,
                      maxLines: 1,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: color,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // Icons only: the name shows on hover and long press.
    return showLabel ? item : Tooltip(message: destination.label, child: item);
  }
}

class _Separator extends StatelessWidget {
  const _Separator({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 28,
    margin: const EdgeInsets.symmetric(horizontal: 8),
    color: color,
  );
}

class _Brand extends StatelessWidget {
  const _Brand({required this.wordmark});

  final bool wordmark;

  @override
  Widget build(BuildContext context) {
    // The Sparq mark (#219), with the Fredoka wordmark (#297) on wide
    // windows. Read once as "Sparq".
    return Semantics(
      label: Brand.name,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(left: 6, right: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandLogo(size: 30),
            if (wordmark) ...[
              const SizedBox(width: 8),
              // A logo: it keeps its size when the reading text is larger.
              Text(
                Brand.name,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontFamily: Brand.font,
                  fontSize: 22,
                  fontWeight: FontWeight.w500,
                  fontVariations: const [FontVariation.weight(500)],
                  height: 1,
                  color: AppPalette.of(context).ink,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
