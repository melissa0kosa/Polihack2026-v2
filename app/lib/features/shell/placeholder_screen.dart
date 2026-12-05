import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';

/// Stand-in for a section whose screen is built in a later issue.
class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({super.key, required this.destination});

  final AppDestination destination;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(destination.label)),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(destination.icon, size: 48, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text('Coming soon', style: theme.textTheme.bodyLarge),
          ],
        ),
      ),
    );
  }
}
