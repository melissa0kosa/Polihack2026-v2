import 'package:material_ui/material_ui.dart';

/// A top-level section reachable from the sidebar.
class AppDestination {
  const AppDestination({
    required this.path,
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String path;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// Sidebar order. The branch index in the router matches this list.
const appDestinations = <AppDestination>[
  AppDestination(
    path: '/today',
    label: 'Today',
    icon: Icons.wb_twilight_outlined,
    selectedIcon: Icons.wb_twilight,
  ),
  AppDestination(
    path: '/courses',
    label: 'Courses',
    icon: Icons.school_outlined,
    selectedIcon: Icons.school,
  ),
  AppDestination(
    path: '/plan',
    label: 'Study plan',
    icon: Icons.calendar_month_outlined,
    selectedIcon: Icons.calendar_month,
  ),
  AppDestination(
    path: '/sources',
    label: 'Sources',
    icon: Icons.folder_outlined,
    selectedIcon: Icons.folder,
  ),
  AppDestination(
    path: '/settings',
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
  ),
];
