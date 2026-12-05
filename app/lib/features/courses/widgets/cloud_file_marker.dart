import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/lecture_files.dart';

/// Icon and text for where a lecture file is (contracts §2.17, #263).
(IconData, String) cloudFileLook(CloudFileState state) => switch (state) {
  CloudFileState.inCloud => (
    Icons.cloud_done_outlined,
    'In the cloud: opens on all your devices',
  ),
  CloudFileState.uploading => (
    Icons.cloud_upload_outlined,
    'Uploading to the cloud',
  ),
  CloudFileState.waiting => (Icons.cloud_queue, 'Waiting to upload'),
  CloudFileState.failed => (
    Icons.cloud_off_outlined,
    'Upload failed: it tries again by itself',
  ),
  CloudFileState.onlyOnThisDevice => (
    Icons.laptop_outlined,
    'Only on this device: upload is off in Settings',
  ),
  CloudFileState.notOnThisDevice => (
    Icons.devices_other_outlined,
    'Only on another device',
  ),
  CloudFileState.notUploadable => (
    Icons.laptop_outlined,
    'Only on this device: too large or not a document',
  ),
};

/// A small icon with a tooltip saying where a lecture file is. Shows nothing
/// while loading or when there are no files to show (demo samples).
class CloudFileMarker extends ConsumerWidget {
  const CloudFileMarker({super.key, required this.sourceFileId});

  final String sourceFileId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(cloudFileStateProvider(sourceFileId)).value;
    if (state == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final (icon, label) = cloudFileLook(state);
    // The tooltip is also the label for screen readers.
    return Tooltip(
      message: label,
      child: Icon(
        icon,
        key: ValueKey('cloud-$sourceFileId-${state.name}'),
        size: 16,
        color: state == CloudFileState.failed ? scheme.error : scheme.outline,
      ),
    );
  }
}

/// "Open file": opens the lecture's file in its default app, downloading the
/// cloud copy first when it is not on this device. Hidden when there are no
/// files to show (demo samples).
class OpenLectureFileButton extends ConsumerStatefulWidget {
  const OpenLectureFileButton({super.key, required this.lectureId});

  final String lectureId;

  @override
  ConsumerState<OpenLectureFileButton> createState() =>
      _OpenLectureFileButtonState();
}

class _OpenLectureFileButtonState extends ConsumerState<OpenLectureFileButton> {
  bool _opening = false;

  Future<void> _open(LectureFiles files) async {
    setState(() => _opening = true);
    final messenger = ScaffoldMessenger.of(context);
    final error = await files.open(widget.lectureId);
    if (!mounted) return;
    setState(() => _opening = false);
    if (error != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final files = ref.watch(lectureFilesProvider);
    if (files == null) return const SizedBox.shrink();
    final onPressed = _opening ? null : () => _open(files);
    final Widget icon = _opening
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.open_in_new);
    // Narrow windows: an icon with a tooltip, so the toolbar fits.
    if (MediaQuery.sizeOf(context).width < 900) {
      return IconButton(
        tooltip: _opening ? 'Opening…' : 'Open file',
        onPressed: onPressed,
        icon: icon,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: TextButton.icon(
        onPressed: onPressed,
        icon: icon,
        label: Text(_opening ? 'Opening…' : 'Open file'),
      ),
    );
  }
}
