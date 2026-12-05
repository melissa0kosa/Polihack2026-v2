import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db/database.dart';
import '../watcher/lecture_files.dart';
import 'subject_matcher.dart';

/// Runs a program and returns its standard output (for tests: a fake `reg query`).
typedef ProcessRunner = Future<String> Function(String exe, List<String> args);

Future<String> _runProcess(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  return r.exitCode == 0 ? r.stdout as String : '';
}

/// Finds the courses matching what the student typed (issue #95), for the onboarding
/// "find it" step: the app's Moodle and folder courses, and Teams / SharePoint folders that
/// OneDrive syncs to this PC but the app does not watch yet.
class CourseFinder {
  CourseFinder(
    this._db, {
    ProcessRunner? run,
    Map<String, String>? environment,
    bool? isWindows,
  }) : _run = run ?? _runProcess,
       _environment = environment ?? Platform.environment,
       _isWindows = isWindows ?? Platform.isWindows;

  final AppDatabase _db;
  final ProcessRunner _run;
  final Map<String, String> _environment;
  final bool _isWindows;

  Future<List<CourseMatch>> find(String subject, {int limit = 5}) async =>
      matchSubject(subject, await candidates(), limit: limit);

  Future<List<MatchCandidate>> candidates() async {
    final rows = await _db
        .customSelect(
          'SELECT c.id, c.name, c.code, c.source, c.folder_path, '
          '(SELECT COUNT(*) FROM lectures l '
          'WHERE l.course_id = c.id AND l.deleted_at IS NULL) AS lectures '
          'FROM courses c WHERE c.deleted_at IS NULL',
          readsFrom: {_db.courses, _db.lectures},
        )
        .get();
    final courses = [
      for (final r in rows)
        MatchCandidate(
          source: r.read<String>('source') == 'moodle'
              ? MatchSource.moodle
              : MatchSource.folder,
          courseId: r.read<String>('id'),
          name: r.read<String>('name'),
          code: r.readNullable<String>('code'),
          path: r.readNullable<String>('folder_path'),
          lectureCount: r.read<int>('lectures'),
        ),
    ];
    final watched = [
      for (final c in courses)
        if (c.path != null) _key(c.path!),
    ];
    final synced = [
      for (final folder in await syncedFolders())
        if (!watched.any((w) => _inside(_key(folder), w)))
          MatchCandidate(
            source: MatchSource.syncedFolder,
            name: _displayName(folder),
            path: folder,
          ),
    ];
    return [...courses, ...synced];
  }

  /// Teams / SharePoint libraries OneDrive syncs (from the registry), and their first-level
  /// folders (channels). The personal OneDrive folder itself is left out.
  Future<List<String>> syncedFolders() async {
    final folders = <String>[];
    for (final mount in await oneDriveLibraries(
      run: _run,
      environment: _environment,
      isWindows: _isWindows,
    )) {
      final dir = Directory(mount);
      folders.add(mount);
      try {
        for (final e in dir.listSync(followLinks: false)) {
          if (e is Directory && !isIgnoredFile(e.path)) folders.add(e.path);
        }
      } on FileSystemException catch (e) {
        debugPrint('CourseFinder: cannot list $mount: $e');
      }
    }
    return folders;
  }

  /// "…\Uni\Fundamental Algorithms - Documents\Lectures" → "Fundamental Algorithms Lectures".
  static String _displayName(String path) {
    final parts = path
        .split(RegExp(r'[\\/]'))
        .where((p) => p.isNotEmpty)
        .toList();
    final last = parts.isEmpty ? path : parts.last;
    final strip = RegExp(
      r'\s+-\s+(Documents|Documente|Shared Documents)$',
      caseSensitive: false,
    );
    if (parts.length >= 2 &&
        RegExp(r'\s-\s').hasMatch(parts[parts.length - 2])) {
      return '${parts[parts.length - 2].replaceAll(strip, '')} $last';
    }
    return last.replaceAll(strip, '');
  }

  static String _key(String path) {
    final p = path.replaceAll(RegExp(r'[\\/]+$'), '');
    return Platform.isLinux ? p : p.toLowerCase();
  }

  static bool _inside(String path, String folder) =>
      path == folder ||
      path.startsWith('$folder\\') ||
      path.startsWith('$folder/');
}

/// The Teams / SharePoint libraries OneDrive syncs to this PC that exist on disk (their
/// `MountPoint`s in the registry), without the personal OneDrive folder. Empty off Windows
/// or when the registry cannot be read.
Future<List<String>> oneDriveLibraries({
  ProcessRunner? run,
  Map<String, String>? environment,
  bool? isWindows,
}) async {
  if (!(isWindows ?? Platform.isWindows)) return const [];
  final env = environment ?? Platform.environment;
  final String output;
  try {
    output = await (run ?? _runProcess)('reg', [
      'query',
      r'HKCU\Software\SyncEngines\Providers\OneDrive',
      '/s',
      '/v',
      'MountPoint',
    ]);
  } catch (e) {
    debugPrint('CourseFinder: cannot read OneDrive libraries: $e');
    return const [];
  }
  final personal = {
    for (final v in ['OneDrive', 'OneDriveCommercial', 'OneDriveConsumer'])
      if (env[v] case final p? when p.isNotEmpty) CourseFinder._key(p),
  };
  final mounts = <String>[];
  for (final line in output.split(RegExp(r'\r?\n'))) {
    final m = RegExp(r'^\s*MountPoint\s+REG_\w+\s+(.+?)\s*$').firstMatch(line);
    if (m == null) continue;
    final mount = m.group(1)!;
    if (personal.contains(CourseFinder._key(mount))) continue;
    if (!Directory(mount).existsSync()) continue;
    mounts.add(mount);
  }
  return mounts;
}

/// For the onboarding screen: `await ref.read(courseFinderProvider).find('algoritmi')`.
final courseFinderProvider = Provider<CourseFinder>(
  (ref) => CourseFinder(ref.watch(appDatabaseProvider)),
);
