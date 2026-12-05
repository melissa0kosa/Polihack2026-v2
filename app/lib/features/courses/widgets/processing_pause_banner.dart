import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/processing_status.dart';

/// "Daily AI limit reached…" while processing waits for the AI quota (#127).
/// Shows nothing otherwise.
class ProcessingPauseBanner extends ConsumerWidget {
  const ProcessingPauseBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pause = ref.watch(lecturePauseProvider);
    if (pause == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: const ValueKey('processing-pause'),
      color: scheme.tertiaryContainer,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: ListTile(
        leading: Icon(
          Icons.hourglass_bottom,
          color: scheme.onTertiaryContainer,
        ),
        title: Text(
          pauseMessage(pause, ref.watch(pauseClockProvider)()),
          style: TextStyle(color: scheme.onTertiaryContainer),
        ),
      ),
    );
  }
}
