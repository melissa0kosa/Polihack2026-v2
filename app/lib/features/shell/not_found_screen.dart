import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Shown for an address that has no route.
class NotFoundScreen extends StatelessWidget {
  const NotFoundScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.explore_off, size: 48, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text('Page not found', style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.go('/courses'),
              child: const Text('Go to Courses'),
            ),
          ],
        ),
      ),
    );
  }
}
