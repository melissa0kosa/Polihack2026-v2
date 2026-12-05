import 'dart:async';
import 'dart:io';

/// Health of a watched folder.
enum FolderStatus {
  /// Being watched; new lecture files are picked up.
  watching,

  /// The folder no longer exists (moved, deleted, sync client signed out).
  missing,

  /// It exists but cannot be read.
  error,
}

/// A folder on this device that is watched for lecture files. Local only,
/// never synced (contracts §2.1 `folder_path`).
class WatchedFolder {
  const WatchedFolder({
    required this.id,
    required this.path,
    this.status = FolderStatus.watching,
    this.lectureCount = 0,
  });

  final String id;
  final String path;
  final FolderStatus status;

  /// Lecture files found in it so far.
  final int lectureCount;

  /// Last path segment, e.g. "Algorithms" for `C:\…\Algorithms`.
  String get name {
    final parts = path
        .split(RegExp(r'[\\/]'))
        .where((p) => p.isNotEmpty)
        .toList();
    return parts.isEmpty ? path : parts.last;
  }
}

/// Why a folder could not be added.
enum FolderErrorCode { alreadyWatched, notFound, insideWatched, unknown }

class FolderException implements Exception {
  const FolderException(this.code, {this.containedIn});

  final FolderErrorCode code;

  /// For [FolderErrorCode.insideWatched]: the watched folder that contains the
  /// picked one (#148).
  final String? containedIn;

  String get message => switch (code) {
    FolderErrorCode.alreadyWatched => 'This folder is already watched.',
    FolderErrorCode.notFound => 'This folder does not exist.',
    FolderErrorCode.insideWatched => switch (containedIn) {
      final String outer =>
        'This folder is inside “${WatchedFolder(id: '', path: outer).name}”, '
            'which is already watched. Remove it first, then pick the folder '
            'you want. A folder of synced Teams becomes one course per team.',
      null => 'This folder is inside a folder that is already watched.',
    },
    FolderErrorCode.unknown => 'The folder could not be added.',
  };

  @override
  String toString() => 'FolderException($code)';
}

/// The folder watcher seen from the Sources screen. The folder watcher (#14)
/// implements this.
abstract interface class WatchedFoldersService {
  /// Emits the folders now and after every change.
  Stream<List<WatchedFolder>> watchFolders();

  /// Starts watching [path]. Throws [FolderException].
  Future<void> addFolder(String path);

  /// Stops watching. Lectures already found stay in the app.
  Future<void> removeFolder(String id);

  /// True while this is a stand-in that does not watch anything.
  bool get isDemo;
}

/// Stand-in until #14: keeps the list in memory for this session.
class InMemoryWatchedFoldersService implements WatchedFoldersService {
  InMemoryWatchedFoldersService({
    List<WatchedFolder> folders = const [],
    bool Function(String path)? exists,
    this.isDemo = true,
  }) : _folders = [...folders],
       _exists = exists ?? ((path) => Directory(path).existsSync());

  final List<WatchedFolder> _folders;
  final bool Function(String path) _exists;
  final _changes = StreamController<void>.broadcast();
  int _nextId = 1;

  @override
  final bool isDemo;

  @override
  Stream<List<WatchedFolder>> watchFolders() {
    StreamSubscription<void>? sub;
    late final StreamController<List<WatchedFolder>> controller;
    List<WatchedFolder> read() => [
      for (final f in _folders)
        _exists(f.path) ? f : _withStatus(f, FolderStatus.missing),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    controller = StreamController(
      onListen: () {
        controller.add(read());
        sub = _changes.stream.listen((_) => controller.add(read()));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> addFolder(String path) async {
    final normalized = normalizeFolderPath(path);
    if (normalized.isEmpty) {
      throw const FolderException(FolderErrorCode.notFound);
    }
    final key = normalized.toLowerCase();
    for (final f in _folders) {
      final existing = normalizeFolderPath(f.path).toLowerCase();
      if (existing == key) {
        throw const FolderException(FolderErrorCode.alreadyWatched);
      }
      if (key.startsWith('$existing${Platform.pathSeparator}') ||
          key.startsWith('$existing/')) {
        throw FolderException(
          FolderErrorCode.insideWatched,
          containedIn: f.path,
        );
      }
    }
    if (!_exists(normalized)) {
      throw const FolderException(FolderErrorCode.notFound);
    }
    _folders.add(WatchedFolder(id: 'folder-${_nextId++}', path: normalized));
    _notify();
  }

  @override
  Future<void> removeFolder(String id) async {
    _folders.removeWhere((f) => f.id == id);
    _notify();
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> dispose() => _changes.close();
}

WatchedFolder _withStatus(WatchedFolder f, FolderStatus status) =>
    WatchedFolder(
      id: f.id,
      path: f.path,
      status: status,
      lectureCount: f.lectureCount,
    );

/// Trims whitespace and trailing separators (but keeps a drive root like
/// `C:\` or `/`).
String normalizeFolderPath(String path) {
  var p = path.trim();
  while (p.length > 1 &&
      (p.endsWith(r'\') || p.endsWith('/')) &&
      !RegExp(r'^[A-Za-z]:[\\/]$').hasMatch(p)) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}
