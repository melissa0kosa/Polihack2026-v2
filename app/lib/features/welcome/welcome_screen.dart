import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../account/data/account_providers.dart';
import '../account/widgets/account_form.dart';
import 'brand.dart';
import 'data/auth_gate.dart';

/// Sign in or create an account; the app opens only after that.
class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  static const path = '/welcome';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final locked = ref.watch(authGateProvider) == AuthGate.unlock
        ? ref.watch(accountUserProvider).value?.email
        : null;
    final form = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      // A new form when the account changes (e.g. after "Use another
      // account"), so no old text or step is left over.
      child: AccountForm(key: ValueKey(locked), lockedEmail: locked),
    );

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth >= 900) {
            return Row(
              children: [
                Expanded(
                  child: ColoredBox(
                    color: theme.colorScheme.surfaceContainerLow,
                    child: const Center(child: BrandBlock(logoSize: 96)),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(40),
                      child: form,
                    ),
                  ),
                ),
              ],
            );
          }
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
              child: Column(
                children: [
                  const BrandBlock(logoSize: 64),
                  const SizedBox(height: 40),
                  form,
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
