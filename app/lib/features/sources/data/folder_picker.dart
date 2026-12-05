import 'package:file_picker/file_picker.dart';

/// Opens the system folder dialog. Returns the folder path, or null when
/// cancelled.
abstract interface class FolderPicker {
  Future<String?> pickFolder();
}

class SystemFolderPicker implements FolderPicker {
  const SystemFolderPicker();

  @override
  Future<String?> pickFolder() async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: "Choose the course folder (files inside aren't shown here)",
    );
    if (uri == null) return null;
    // Desktop returns file: URIs; keep anything else (e.g. content:// on
    // Android) as text.
    return uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
  }
}
