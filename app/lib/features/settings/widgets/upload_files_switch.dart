import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../courses/data/lecture_files.dart';

/// "Upload lecture files to the cloud", for this device only (#188, #263).
class UploadFilesSwitch extends ConsumerWidget {
  const UploadFilesSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(fileUploadEnabledProvider).value;
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Upload lecture files to the cloud'),
      subtitle: Text(
        enabled == false
            ? 'Off on this device: its lecture files open only here.'
            : 'PDFs and slides up to 50 MB, so they open on your other '
                  'devices. Only for this device.',
      ),
      value: enabled ?? true,
      onChanged: enabled == null
          ? null
          : (v) async {
              try {
                await ref.read(fileUploadSettingsProvider).save(enabled: v);
              } catch (_) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Could not save. Try again.')),
                );
              }
            },
    );
  }
}
