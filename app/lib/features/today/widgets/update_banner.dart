import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/updates/update_checker.dart';

/// Opens a link in the browser; true when it opened. A provider so tests can swap it.
final openInBrowserProvider = Provider<Future<bool> Function(Uri url)>(
  (ref) => (url) async {
    try {
      return await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  },
);

/// "Sparq 0.1.1 is available" with Download and Not now, when a newer installer is out
/// (#260). Download opens the installer in the browser; nothing installs by itself. Shows
/// nothing otherwise, also while checking and when the check failed.
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(availableUpdateProvider).value;
    if (update == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final onColor = scheme.onSecondaryContainer;
    return Card(
      key: const ValueKey('update-banner'),
      color: scheme.secondaryContainer,
      margin: const EdgeInsets.only(bottom: 20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.system_update_alt, color: onColor),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    'Sparq ${update.version} is available',
                    style: TextStyle(color: onColor),
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: () =>
                      ref.read(availableUpdateProvider.notifier).skip(),
                  child: const Text('Not now'),
                ),
                FilledButton.icon(
                  onPressed: () => _download(context, ref, update),
                  icon: const Icon(Icons.download),
                  label: const Text('Download'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _download(
    BuildContext context,
    WidgetRef ref,
    AppUpdate update,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final opened = await ref.read(openInBrowserProvider)(
      Uri.parse(update.downloadUrl),
    );
    if (!opened) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            "Couldn't open the browser. Download it from ${update.downloadUrl}",
          ),
        ),
      );
    }
  }
}
