import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// "Upload lecture files to the cloud" (contracts §2.17, #188): **per device**, not synced,
/// **on by default**. Turning it off stops new uploads from this device; it never deletes
/// cloud copies. Kept in a small JSON file in the app's data folder, like reminders on/off.
class FileUploadSettings {
  FileUploadSettings({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  final _changes = StreamController<bool>.broadcast();
  bool? _enabled;

  Future<File> get _file async => File(
    '${(await _directory()).path}${Platform.pathSeparator}file_upload.json',
  );

  /// Whether this device uploads lecture files. True when never set or unreadable.
  Future<bool> load() async {
    if (_enabled case final enabled?) return enabled;
    var loaded = true;
    try {
      final file = await _file;
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json case {'enabled': final bool enabled}) loaded = enabled;
      }
    } catch (e) {
      debugPrint('File upload setting unreadable, using on: $e');
    }
    // A save made while the file was being read is newer: keep it (as in #161).
    return _enabled ??= loaded;
  }

  Future<void> save({required bool enabled}) async {
    _enabled = enabled;
    final file = await _file;
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode({'enabled': enabled}));
    if (!_changes.isClosed) _changes.add(enabled);
  }

  /// The setting now, then after every [save].
  Stream<bool> watch() async* {
    final changes = _changes.stream;
    yield await load();
    yield* changes;
  }

  Future<void> dispose() => _changes.close();
}
