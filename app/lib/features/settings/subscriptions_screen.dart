import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'usage_screen.dart';

/// Your plan (#299). Sparq is free during the beta; paid plans are not
/// defined yet, so there is nothing to choose here.
class SubscriptionsScreen extends StatelessWidget {
  const SubscriptionsScreen({super.key});

  static const path = '/settings/subscriptions';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Subscription')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.workspace_premium_outlined,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Free beta',
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                          const Chip(label: Text('Your plan')),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Everything is included while Sparq is in beta.',
                        style: theme.textTheme.bodyLarge,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // Usage left the profile menu; it lives with the plan.
              ListTile(
                leading: const Icon(Icons.insights_outlined),
                title: const Text('Usage'),
                subtitle: const Text('Study time, lectures and cards'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go(UsageScreen.path),
              ),
              ListTile(
                leading: const Icon(Icons.schedule),
                title: const Text('Paid plans'),
                subtitle: const Text('Coming after the beta.'),
                enabled: false,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
