import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:watcher/watcher.dart';

import '../../features/sources/data/watched_folders.dart';
import '../db/database.dart';
import '../onboarding/course_finder.dart' show oneDriveLibraries;
import 'lecture_files.dart';
import 'parent_folders.dart';

/// Paths of files that were added or changed below a folder.
typedef FolderEventSource = Stream<String> Function(String folder);

Stream<String> _directoryEvents(String folder) =>
    DirectoryWatcher(folder).events
        .where((e) => e.type != ChangeType.REMOVE)
        .map((e) => e.path);

/// Watches folders on this device for lecture files (issue #14).
///
/// - Each watched folder is a course (`source = folder`) whose local-only `folder_path` is the
///   folder. Folders are watched recursively.
/// - A lecture file (contracts §3.2, see [lectureMimeType]) becomes a `source_files` row and a
///   `pending` lecture, both marked dirty for sync. The upload queue picks pending lectures up.
/// - Files are read only once their size and modification time stop changing, so files that
///   are still being copied or synced are not hashed half-way.
/// - Files are deduplicated per course by SHA-256: a copy is skipped, a moved or renamed file
///   updates its path, and a changed file sends its lecture back to `pending`.
/// - [start] rescans every folder (files added while the app was closed), then watches them.
///   Folders that are missing are checked again every [recheckInterval].
/// - Picking the folder OneDrive syncs Teams libraries into (the parent of at least one
///   library) makes each library in it its own course (#148); its other subfolders are not
///   courses. The parent is remembered in [ParentFolders], so libraries that appear in it
///   later become courses too, except ones the student unlinked.
class FolderWatcherService implements WatchedFoldersService {
  FolderWatcherService(
    this._db, {
    FolderEventSource? events,
    this.settleDelay = const Duration(seconds: 2),
    this.recheckInterval = const Duration(seconds: 30),
    this.outputLanguage = 'en',
    DateTime Function()? clock,
    Random? random,
    Future<List<String>> Function()? syncedLibraries,
    ParentFolders? parentFolders,
  }) : _events = events ?? _directoryEvents,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure(),
       _syncedLibraries = syncedLibraries ?? oneDriveLibraries,
       _parents = parentFolders ?? ParentFolders();

  final AppDatabase _db;
  final FolderEventSource _events;
  final DateTime Function() _clock;
  final Random _random;

  /// The Teams / SharePoint libraries OneDrive syncs to this PC.
  final Future<List<String>> Function() _syncedLibraries;
  final ParentFolders _parents;

  /// How long a file must stay unchanged before it is read.
  final Duration settleDelay;
  final Duration recheckInterval;

  /// Language of new lectures' notes. There is no user setting yet.
  final String outputLanguage;

  /// Watcher per course id.
  final _watchers = <String, StreamSubscription<String>>{};

  /// Courses whose watcher failed (folder unreadable).
  final _failed = <String>{};

  /// Files waiting to settle, by path.
  final _settling = <String, Timer>{};
  final _statusChanges = StreamController<void>.broadcast();
  Timer? _recheck;
  Future<void> _serial = Future.value();

  /// The latest folder refresh (rescan), for [idle].
  Future<void> _refreshing = Future.value();
  bool _started = false;
  bool _disposed = false;

  @override
  bool get isDemo => false;

  DateTime get _now => _clock().toUtc();

  /// Rescans and watches every watched folder. Safe to call more than once.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    await _refreshWatchers(rescan: true);
  }

  Future<void> dispose() async {
    _disposed = true;
    _recheck?.cancel();
    for (final t in _settling.values) {
      t.cancel();
    }
    _settling.clear();
    for (final w in _watchers.values) {
      await w.cancel();
    }
    _watchers.clear();
    await _statusChanges.close();
    await _serial;
  }

  // --- WatchedFoldersService -------------------------------------------------

  @override
  Stream<List<WatchedFolder>> watchFolders() {
    final query = _db
        .customSelect(
          'SELECT c.id, c.folder_path, '
          '(SELECT COUNT(*) FROM lectures l '
          'WHERE l.course_id = c.id AND l.deleted_at IS NULL) AS lecture_count '
          'FROM courses c '
          'WHERE c.folder_path IS NOT NULL AND c.deleted_at IS NULL',
          readsFrom: {_db.courses, _db.lectures},
        )
        .watch();

    late final StreamController<List<WatchedFolder>> controller;
    StreamSubscription<List<QueryRow>>? rowsSub;
    StreamSubscription<void>? statusSub;
    List<QueryRow>? last;
    void emit() {
      final rows = last;
      if (rows == null || controller.isClosed) return;
      controller.add(
        [
          for (final r in rows)
            WatchedFolder(
              id: r.read<String>('id'),
              path: r.read<String>('folder_path'),
              lectureCount: r.read<int>('lecture_count'),
              status: _statusOf(
                r.read<String>('id'),
                r.read<String>('folder_path'),
              ),
            ),
        ]..sort((a, b) => naturalCompare(a.name, b.name)),
      );
    }

    controller = StreamController(
      onListen: () {
        rowsSub = query.listen((rows) {
          last = rows;
          emit();
        }, onError: controller.addError);
        if (!_statusChanges.isClosed) {
          statusSub = _statusChanges.stream.listen((_) => emit());
        }
      },
      onCancel: () async {
        await rowsSub?.cancel();
        await statusSub?.cancel();
      },
    );
    return controller.stream;
  }

  @override
  Future<void> addFolder(String path) async {
    final normalized = normalizeFolderPath(path);
    if (normalized.isEmpty) {
      throw const FolderException(FolderErrorCode.notFound);
    }
    final key = _key(normalized);
    for (final course in await _watchedCourses()) {
      final existing = _key(course.folderPath!);
      if (existing == key) {
        throw const FolderException(FolderErrorCode.alreadyWatched);
      }
      if (key.startsWith('$existing\\') || key.startsWith('$existing/')) {
        throw FolderException(
          FolderErrorCode.insideWatched,
          containedIn: course.folderPath,
        );
      }
    }
    if (!Directory(normalized).existsSync()) {
      throw const FolderException(FolderErrorCode.notFound);
    }

    final libraries = _librariesIn(normalized, await _syncedLibraries());
    if (libraries.isNotEmpty) {
      // One course per team folder, not one course for all of them (#148).
      await _parents.add(normalized);
      for (final child in libraries) {
        await _addCourse(child, unlessWatched: true);
      }
    } else {
      await _addCourse(normalized);
    }
    if (_started) unawaited(_refreshWatchers());
  }

  /// Makes [normalized] a watched course, reusing an unlinked course with its name. With
  /// [unlessWatched], does nothing when it is already watched or inside a watched folder;
  /// checked in the same transaction, so the recheck timer and a pick can't both add it.
  Future<void> _addCourse(
    String normalized, {
    bool unlessWatched = false,
  }) async {
    try {
      await _db.transaction(() async {
        if (unlessWatched && await _isWatchedOrInside(normalized)) return;
        final reuse = await _reusableCourse(fileNameOf(normalized));
        final now = _now;
        if (reuse != null) {
          // Re-added, or added on another device: keep the course and its lectures.
          await (_db.update(_db.courses)..where((c) => c.id.equals(reuse.id)))
              .write(CoursesCompanion(folderPath: Value(normalized)));
        } else {
          await _db
              .into(_db.courses)
              .insert(
                CoursesCompanion.insert(
                  id: _uuid(),
                  name: fileNameOf(normalized),
                  source: 'folder',
                  folderPath: Value(normalized),
                  createdAt: Value(now),
                  updatedAt: Value(now),
                  dirty: const Value(true),
                ),
              );
        }
      });
    } on FolderException {
      rethrow;
    } catch (e) {
      debugPrint('FolderWatcher: could not add $normalized: $e');
      throw const FolderException(FolderErrorCode.unknown);
    }
  }

  /// The synced [libraries] directly inside [folder], in natural name order. Other
  /// subfolders are left out: the school OneDrive folder holds Teams shortcuts next to
  /// "Meetings", "Recordings" and the student's own files, which are not courses.
  List<String> _librariesIn(String folder, List<String> libraries) {
    final key = _key(folder);
    return [
      for (final library in libraries)
        if (_key(Directory(library).parent.path) == key &&
            !isIgnoredFile(library) &&
            Directory(library).existsSync())
          normalizeFolderPath(library),
    ]..sort((a, b) => naturalCompare(fileNameOf(a), fileNameOf(b)));
  }

  /// [folder] is watched, or inside a watched folder.
  Future<bool> _isWatchedOrInside(String folder) async {
    final key = _key(folder);
    for (final course in await _watchedCourses()) {
      final existing = _key(course.folderPath!);
      if (key == existing ||
          key.startsWith('$existing\\') ||
          key.startsWith('$existing/')) {
        return true;
      }
    }
    return false;
  }

  /// New team folders in the picked parent folders become courses.
  Future<void> _addNewSubfolders() async {
    final parents = await _parents.load();
    if (parents.isEmpty) return;
    final libraries = await _syncedLibraries();
    for (final parent in parents) {
      if (_disposed) return;
      for (final child in _librariesIn(parent.path, libraries)) {
        if (ParentFolders.isSkipped(parent, child)) continue;
        if (await _isWatchedOrInside(child)) continue;
        try {
          await _addCourse(child, unlessWatched: true);
        } on FolderException catch (e) {
          debugPrint('FolderWatcher: could not add $child: $e');
        }
      }
    }
  }

  @override
  Future<void> removeFolder(String id) async {
    final course = await (_db.select(
      _db.courses,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
    // A team folder of a picked parent folder is not added back by itself (#148).
    if (course?.folderPath case final path?) await _parents.skip(path);
    // Only the local link goes; the course and its lectures stay (and keep syncing).
    await (_db.update(_db.courses)..where((c) => c.id.equals(id))).write(
      const CoursesCompanion(folderPath: Value(null)),
    );
    // The course's folder sources lose their path on this device too (§2.13, local only).
    await (_db.update(_db.courseSources)
          ..where((s) => s.courseId.equals(id) & s.kind.equals('folder')))
        .write(const CourseSourcesCompanion(folderPath: Value(null)));
    await _watchers.remove(id)?.cancel();
    _failed.remove(id);
    _notifyStatus();
  }

  // --- Scanning ----------------------------------------------------------------

  /// Reads every lecture file below the course's folder, in natural name order. Returns the
  /// number of new lectures.
  Future<int> scanFolder(String courseId) => _serialized(() async {
    final course = await (_db.select(
      _db.courses,
    )..where((c) => c.id.equals(courseId))).getSingleOrNull();
    final folder = course?.folderPath;
    if (folder == null || !Directory(folder).existsSync()) return 0;

    final files = <String>[];
    try {
      await for (final entity in Directory(
        folder,
      ).list(recursive: true, followLinks: false)) {
        if (entity is File &&
            lectureMimeType(entity.path) != null &&
            !isInIgnoredFolder(folder, entity.path)) {
          files.add(entity.path);
        }
      }
    } on FileSystemException catch (e) {
      debugPrint('FolderWatcher: cannot list $folder: $e');
      _failed.add(courseId);
      _notifyStatus();
    }
    files.sort(
      (a, b) => naturalCompare(
        a.substring(folder.length),
        b.substring(folder.length),
      ),
    );

    var added = 0;
    for (final path in files) {
      // Nested watched folders own their own files.
      if (await _courseIdFor(path) != courseId) continue;
      if (await _ingest(courseId, path)) added++;
    }
    return added;
  });

  /// Reads one file of a watched course again now, e.g. for "Resync lecture" (#143). A changed
  /// file sends its lecture back to `pending`; an unchanged one is not even hashed.
  Future<void> rescanFile(String courseId, String path) =>
      _serialized(() => _ingest(courseId, path));

  // --- Watching ------------------------------------------------------------------

  /// Never throws: it runs from timers and unawaited calls.
  Future<void> _refreshWatchers({bool rescan = false}) =>
      _refreshing = _refreshWatchersSafe(rescan: rescan);

  Future<void> _refreshWatchersSafe({required bool rescan}) async {
    try {
      await _refreshWatchersUnsafe(rescan: rescan);
    } catch (e) {
      debugPrint('FolderWatcher: refresh failed: $e');
    }
  }

  /// Resolves once no rescan, settling file or import is pending (for tests: no fixed
  /// sleeps, #123). File events the system has not delivered yet are not known here.
  @visibleForTesting
  Future<void> get idle async {
    while (true) {
      await _refreshing;
      await _serial;
      if (_settling.isNotEmpty) {
        await Future<void>.delayed(settleDelay);
        continue;
      }
      final refreshing = _refreshing, serial = _serial;
      await Future<void>.delayed(Duration.zero);
      if (identical(refreshing, _refreshing) &&
          identical(serial, _serial) &&
          _settling.isEmpty) {
        return;
      }
    }
  }

  Future<void> _refreshWatchersUnsafe({required bool rescan}) async {
    if (_disposed) return;
    await _addNewSubfolders();
    final courses = await _watchedCourses();
    final ids = {for (final c in courses) c.id};

    for (final id in _watchers.keys.where((id) => !ids.contains(id)).toList()) {
      await _watchers.remove(id)?.cancel();
    }
    for (final course in courses) {
      if (_disposed) return;
      final folder = course.folderPath!;
      final exists = Directory(folder).existsSync();
      final watching = _watchers.containsKey(course.id);
      if (!exists) {
        await _watchers.remove(course.id)?.cancel();
        continue;
      }
      if (watching && !rescan) continue;
      if (!watching) {
        _failed.remove(course.id);
        _watchers[course.id] = _events(folder).listen(
          (path) => _onEvent(folder, path),
          onError: (Object e) {
            debugPrint('FolderWatcher: watching $folder failed: $e');
            _watchers.remove(course.id)?.cancel();
            _failed.add(course.id);
            _notifyStatus();
          },
          cancelOnError: true,
        );
      }
      // A folder that (re)appeared, or the start-up rescan, picks up what was missed.
      await scanFolder(course.id);
    }
    _notifyStatus();

    _recheck?.cancel();
    if (!_disposed &&
        (courses.isNotEmpty || (await _parents.load()).isNotEmpty)) {
      _recheck = Timer(recheckInterval, () => _refreshWatchers());
    }
  }

  void _onEvent(String folder, String path) {
    if (_disposed ||
        lectureMimeType(path) == null ||
        isInIgnoredFolder(folder, path)) {
      return;
    }
    _settle(path, _statOf(path));
  }

  /// Waits until the file stops changing, then reads it.
  void _settle(String path, FileStat? previous) {
    _settling.remove(path)?.cancel();
    _settling[path] = Timer(settleDelay, () {
      _settling.remove(path);
      if (_disposed) return;
      final current = _statOf(path);
      if (current == null || current.type != FileSystemEntityType.file) return;
      if (previous == null ||
          current.size != previous.size ||
          current.modified != previous.modified) {
        _settle(path, current); // still being written
        return;
      }
      unawaited(
        _serialized(() async {
          final courseId = await _courseIdFor(path);
          if (courseId != null) await _ingest(courseId, path);
        }),
      );
    });
  }

  // --- Ingesting -------------------------------------------------------------------

  /// Adds or updates one file. Returns true when a new lecture was created.
  Future<bool> _ingest(String courseId, String path) async {
    final mime = lectureMimeType(path);
    if (mime == null) return false;
    final file = File(path);
    final FileStat stat;
    final String hash;
    try {
      stat = await file.stat();
      if (stat.type != FileSystemEntityType.file || stat.size == 0) {
        return false;
      }
      if (stat.size > maxSizeBytes(mime)) {
        debugPrint('FolderWatcher: skipping $path (too large)');
        return false;
      }
      if (await _isUnchanged(courseId, path, stat)) return false;
      hash = (await sha256.bind(file.openRead()).first).toString();
    } on FileSystemException catch (e) {
      // Locked (still being written) or gone: the next event or rescan retries.
      debugPrint('FolderWatcher: cannot read $path: $e');
      return false;
    }
    if (_disposed) return false;

    return _db.transaction(() async {
      final now = _now;
      final live = (_db.select(_db.sourceFiles)
        ..where((s) => s.courseId.equals(courseId) & s.deletedAt.isNull()));
      final files = await live.get();

      final samePath = files.where(
        (s) => s.localPath != null && _key(s.localPath!) == _key(path),
      );
      if (samePath.isNotEmpty) {
        final existing = samePath.first;
        if (existing.sha256 == hash) {
          // Touched but not changed: remember the new time so it is not hashed again.
          await _updateSourceFile(
            existing.id,
            SourceFilesCompanion(
              fileModifiedAt: Value(stat.modified.toUtc()),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
          return false;
        }
        // The file changed: store the new version and process it again.
        await _updateSourceFile(
          existing.id,
          SourceFilesCompanion(
            sha256: Value(hash),
            sizeBytes: Value(stat.size),
            fileModifiedAt: Value(stat.modified.toUtc()),
            mimeType: Value(mime),
            updatedAt: Value(now),
            dirty: const Value(true),
          ),
        );
        if (existing.lectureId != null) {
          await (_db.update(
            _db.lectures,
          )..where((l) => l.id.equals(existing.lectureId!))).write(
            LecturesCompanion(
              status: const Value('pending'),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
        }
        return false;
      }

      // The SHA-256 check covers the whole course, every source (contracts §2.2).
      final sameHash = files.where((s) => s.sha256 == hash);
      if (sameHash.isNotEmpty) {
        // A record whose file is gone here (moved, renamed, or found on another device) is
        // linked to this file; otherwise this is another copy.
        final gone = sameHash
            .where(
              (s) => s.localPath == null || !File(s.localPath!).existsSync(),
            )
            .firstOrNull;
        final existing = gone ?? sameHash.first;
        if (gone != null) {
          await _updateSourceFile(
            existing.id,
            SourceFilesCompanion(
              localPath: Value(path),
              fileName: Value(fileNameOf(path)),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
        } else if (existing.lectureId != null) {
          // A second copy (another folder, or the same file from Moodle): its own source
          // file, attached to the existing lecture. No new lecture.
          await _db
              .into(_db.sourceFiles)
              .insert(
                SourceFilesCompanion.insert(
                  id: _uuid(),
                  courseId: courseId,
                  lectureId: Value(existing.lectureId),
                  origin: 'folder',
                  fileName: fileNameOf(path),
                  mimeType: mime,
                  sizeBytes: stat.size,
                  sha256: hash,
                  localPath: Value(path),
                  storagePath: Value(existing.storagePath),
                  storedAt: Value(existing.storedAt),
                  fileModifiedAt: stat.modified.toUtc(),
                  createdAt: Value(now),
                  updatedAt: Value(now),
                  dirty: const Value(true),
                ),
              );
        }
        return false; // a copy of a file that is already a lecture
      }

      final orderExpr = _db.lectures.orderIndex.max();
      final maxOrder =
          await (_db.selectOnly(_db.lectures)
                ..addColumns([orderExpr])
                ..where(
                  _db.lectures.courseId.equals(courseId) &
                      _db.lectures.deletedAt.isNull(),
                ))
              .map((r) => r.read(orderExpr))
              .getSingle();

      final sourceFileId = _uuid();
      final lectureId = _uuid();
      await _db
          .into(_db.sourceFiles)
          .insert(
            SourceFilesCompanion.insert(
              id: sourceFileId,
              courseId: courseId,
              lectureId: Value(lectureId),
              origin: 'folder',
              fileName: fileNameOf(path),
              mimeType: mime,
              sizeBytes: stat.size,
              sha256: hash,
              localPath: Value(path),
              fileModifiedAt: stat.modified.toUtc(),
              createdAt: Value(now),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
      await _db
          .into(_db.lectures)
          .insert(
            LecturesCompanion.insert(
              id: lectureId,
              courseId: courseId,
              sourceFileId: sourceFileId,
              title: fileNameOf(path),
              orderIndex: Value(maxOrder == null ? 0 : maxOrder + 1),
              status: const Value('pending'),
              outputLanguage: outputLanguage,
              createdAt: Value(now),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
      return true;
    });
  }

  /// True when the file has the size and modification time stored for it, so it is not
  /// hashed again on every start.
  Future<bool> _isUnchanged(String courseId, String path, FileStat stat) async {
    final files =
        await (_db.select(_db.sourceFiles)..where(
              (s) =>
                  s.courseId.equals(courseId) &
                  s.deletedAt.isNull() &
                  s.localPath.isNotNull(),
            ))
            .get();
    return files.any(
      (s) =>
          _key(s.localPath!) == _key(path) &&
          s.sizeBytes == stat.size &&
          s.fileModifiedAt.difference(stat.modified).inMilliseconds.abs() <
              1000,
    );
  }

  Future<void> _updateSourceFile(String id, SourceFilesCompanion values) =>
      (_db.update(
        _db.sourceFiles,
      )..where((s) => s.id.equals(id))).write(values);

  // --- Helpers ---------------------------------------------------------------------

  Future<List<CourseRow>> _watchedCourses() => (_db.select(
    _db.courses,
  )..where((c) => c.folderPath.isNotNull() & c.deletedAt.isNull())).get();

  /// A folder course without a local folder and with this name, to reuse instead of creating
  /// a duplicate.
  Future<CourseRow?> _reusableCourse(String name) async {
    final candidates =
        await (_db.select(_db.courses)
              ..where(
                (c) =>
                    c.source.equals('folder') &
                    c.folderPath.isNull() &
                    c.deletedAt.isNull(),
              )
              ..orderBy([(c) => OrderingTerm(expression: c.createdAt)]))
            .get();
    for (final c in candidates) {
      if (c.name.toLowerCase() == name.toLowerCase()) return c;
    }
    return null;
  }

  /// The watched course whose folder contains [path] (the innermost one).
  Future<String?> _courseIdFor(String path) async {
    final key = _key(path);
    String? best;
    var bestLength = -1;
    for (final c in await _watchedCourses()) {
      final folder = _key(c.folderPath!);
      if ((key.startsWith('$folder\\') || key.startsWith('$folder/')) &&
          folder.length > bestLength) {
        best = c.id;
        bestLength = folder.length;
      }
    }
    return best;
  }

  FolderStatus _statusOf(String courseId, String path) {
    if (!Directory(path).existsSync()) return FolderStatus.missing;
    if (_failed.contains(courseId)) return FolderStatus.error;
    return FolderStatus.watching;
  }

  void _notifyStatus() {
    if (!_statusChanges.isClosed) _statusChanges.add(null);
  }

  /// Runs database work one piece at a time, so two new files never get the same order index.
  Future<T> _serialized<T>(Future<T> Function() work) {
    final result = _serial.then((_) => work());
    _serial = result.then<void>(
      (_) {},
      onError: (Object e, StackTrace s) {
        debugPrint('FolderWatcher: $e\n$s');
      },
    );
    return result;
  }

  static FileStat? _statOf(String path) {
    final stat = FileStat.statSync(path);
    return stat.type == FileSystemEntityType.notFound ? null : stat;
  }

  /// Paths compare case-insensitively on Windows and macOS.
  static String _key(String path) {
    final p = normalizeFolderPath(path);
    return Platform.isLinux ? p : p.toLowerCase();
  }

  /// Random UUID v4 (contracts §1: whoever creates a row creates its id).
  String _uuid() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}'
        '-${h.substring(16, 20)}-${h.substring(20)}';
  }
}

/// The folder watcher, started when first read. Read it at app start so watching survives
/// restarts even before the Sources screen is opened.
final folderWatcherProvider = Provider<FolderWatcherService>((ref) {
  final service = FolderWatcherService(ref.watch(appDatabaseProvider));
  unawaited(service.start());
  ref.onDispose(service.dispose);
  return service;
});
