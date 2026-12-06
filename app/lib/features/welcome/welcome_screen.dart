import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../account/data/account_providers.dart';
import '../account/widgets/account_form.dart';
import '../shell/study_pattern.dart';
import 'brand.dart';
import 'data/auth_gate.dart';
import 'widgets/bulb_card.dart';

/// Sign in or create an account, in a card under a hanging light bulb: lit
/// while typing the email, switched off while typing a password. The app
/// opens only after signing in.
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  static const path = '/welcome';

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  final _lit = ValueNotifier(true);
  final _submitKey = GlobalKey();

  /// Width of the empty strip on the card's left that the bulb hangs in.
  static const _bay = 170.0;

  /// Below this window width the card has no strip and the bulb hangs over
  /// its top edge instead.
  static const _bayMinWidth = 600.0;

  @override
  void dispose() {
    _lit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The app's own fonts, like every other screen (#375); only the Sparq
    // name keeps the wordmark font.
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final locked = ref.watch(authGateProvider) == AuthGate.unlock
        ? ref.watch(accountUserProvider).value?.email
        : null;

    Widget card(double bay) => Card(
      child: Padding(
        padding: EdgeInsets.fromLTRB(28 + bay, 36, 28, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              Brand.name,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontFamily: Brand.font,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            // A new form when the account changes (e.g. after "Use another
            // account"), so no old text or step is left over.
            AccountForm(
              key: ValueKey(locked),
              lockedEmail: locked,
              onPasswordTyping: (typing) => _lit.value = !typing,
              submitKey: _submitKey,
            ),
          ],
        ),
      ),
    );

    return Theme(
      data: theme,
      child: Scaffold(
        body: Stack(
          children: [
            // A soft band of the theme's accent behind the bulb.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: MediaQuery.sizeOf(context).height * 0.42,
              child: ColoredBox(color: scheme.primaryContainer),
            ),
            // A quiet pattern on the band, fading out before the card.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: MediaQuery.sizeOf(context).height * 0.42,
              child: const PatternLayer(
                pattern: StudyPattern.plus,
                from: Alignment.topLeft,
              ),
            ),
            // The room is a little dim; with the bulb off, much more so.
            Positioned.fill(
              child: IgnorePointer(
                child: ValueListenableBuilder<bool>(
                  valueListenable: _lit,
                  builder: (context, lit, _) => AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    color: Colors.black.withValues(alpha: lit ? 0.10 : 0.45),
                  ),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, box) {
                final bay = box.maxWidth >= _bayMinWidth ? _bay : 0.0;
                return Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: box.maxWidth >= 480 ? 24 : 16,
                      vertical: 24,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: 420 + bay),
                      child: BulbCard(
                        lit: _lit,
                        bay: bay,
                        anchor: _submitKey,
                        child: card(bay),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
