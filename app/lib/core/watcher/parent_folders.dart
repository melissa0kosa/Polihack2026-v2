import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// A folder the student picked that holds several courses, one per first-level subfolder
/// (issue #148), e.g. the folder OneDrive syncs every Teams library into.
class ParentFolder {
  const ParentFolder(this.path, {this.skipped = const {}});

  final String path;

  /// Subfolders the student unlinked: never added again on their own.
  final Set<String> skipped;
}

/// The parent folders picked on this device. Local only, never synced (folder paths are
/// per device). Kept in `parent_folders.json` in the app's support directory.
class ParentFolders {
  ParentFolders({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  List<ParentFolder>? _current;

  Future<File> get _file async => File(
    '${(await _directory()).path}${Platform.pathSeparator}parent_folders.json',
  );

  Future<List<ParentFolder>> load() async {
    if (_current != null) return _current!;
    try {
      final file = await _file;
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        final list = json is Map ? json['parents'] : null;
        if (list is List) {
          return _current = [
            for (final p in list)
              if (p is Map && p['path'] is String)
                ParentFolder(
                  p['path'] as String,
                  skipped: {
                    ...((p['skipped'] as List?) ?? const [])
                        .whereType<String>(),
                  },
                ),
          ];
        }
      }
    } catch (e) {
      debugPrint('Parent folders unreadable, none kept: $e');
    }
    return _current = [];
  }

  /// Remembers [path] as a parent folder. Picking it again forgets what was skipped.
  Future<void> add(String path) async {
    final key = _key(path);
    await _save([
      for (final p in await load())
        if (_key(p.path) != key) p,
      ParentFolder(path),
    ]);
  }

  /// [child] of a parent folder was unlinked: do not add it back by itself.
  Future<void> skip(String child) async {
    final parents = await load();
    final parent = parentOf(parents, child);
    if (parent == null) return;
    await _save([
      for (final p in parents)
        if (identical(p, parent))
          ParentFolder(p.path, skipped: {...p.skipped, child})
        else
          p,
    ]);
  }

  /// The parent folder [child] is a first-level subfolder of, if any.
  static ParentFolder? parentOf(List<ParentFolder> parents, String child) {
    final parentKey = _key(Directory(child).parent.path);
    for (final p in parents) {
      if (_key(p.path) == parentKey) return p;
    }
    return null;
  }

  static bool isSkipped(ParentFolder parent, String child) =>
      parent.skipped.any((s) => _key(s) == _key(child));

  Future<void> _save(List<ParentFolder> parents) async {
    _current = parents;
    try {
      final file = await _file;
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'parents': [
            for (final p in parents)
              {'path': p.path, 'skipped': p.skipped.toList()..sort()},
          ],
        }),
      );
    } catch (e) {
      // Kept in memory for this session; the next start falls back to plain folders.
      debugPrint('Parent folders not saved: $e');
    }
  }

  static String _key(String path) {
    final p = path.replaceAll(RegExp(r'[\\/]+$'), '');
    return Platform.isLinux ? p : p.toLowerCase();
  }
}
