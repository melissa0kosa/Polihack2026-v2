import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../db/database.dart';
import '../sync/sync_providers.dart';
import 'cloud_files.dart';
import 'file_upload_settings.dart';

/// Where a lecture file is, for the marker on the lecture page (contracts §2.17, #188).
enum CloudFileState {
  /// A cloud copy exists: the file opens on every device.
  inCloud,

  /// Being uploaded now.
  uploading,

  /// Waiting to be uploaded: queued, offline, or signed out.
  waiting,

  /// The last upload failed; it is retried later by itself.
  failed,

  /// The upload switch is off on this device, so the file stays here.
  onlyOnThisDevice,

  /// Not in the cloud, and its file is on another device.
  notOnThisDevice,

  /// Not uploaded: larger than 50 MB, or not a document (audio, video).
  notUploadable,
}

/// Why [LectureFileUploader.openLectureFile] could not give a file.
enum FileOpenError {
  /// The lecture has no live source file any more.
  deleted,

  /// Only on another device, and not in the cloud (yet).
  notInCloud,

  /// The cloud copy needs an account: signed out, or no Supabase in this build.
  signedOut,

  /// The download failed: no connection, or the server did not answer.
  offline,
}

class FileOpenException implements Exception {
  const FileOpenException(this.error);

  final FileOpenError error;

  @override
  String toString() => 'FileOpenException($error)';
}

/// Uploads the documents of lecture source files to the private `lecture-files` bucket, in the
/// background and **independently of processing**, so a lecture's file is on every device even
/// when it was never processed (contracts §2.17, #188).
///
/// - Uploads live source files with a local copy that are PDF or PPTX up to 50 MB, once per
///   `sha256` (`{user_id}/{sha256}`), then sets `storage_path` and `stored_at` on every live
///   row with that hash; those columns sync as usual.
/// - Deletes the cloud copy once the last live source file with that hash is deleted.
/// - [openLectureFile] gives a local path, downloading the cloud copy when needed.
///
/// Failures are retried with backoff. Nothing happens while signed out or with the per-device
/// switch ([FileUploadSettings]) off. Never throws from the background work.
class LectureFileUploader {
  LectureFileUploader({
    required AppDatabase db,
    required CloudFiles? Function() cloud,
    required String? Function() userId,
    required FileUploadSettings settings,
    required Future<Directory> Function() downloads,
    Stream<Object?>? authChanges,
    DateTime Function()? clock,
    this.retryDelay = const Duration(minutes: 1),
    this.maxRetryDelay = const Duration(minutes: 30),
  }) : _db = db, // ignore: prefer_initializing_formals
       _cloud = cloud, // ignore: prefer_initializing_formals
       _userId = userId, // ignore: prefer_initializing_formals
       _settings = settings, // ignore: prefer_initializing_formals
       _downloads = downloads, // ignore: prefer_initializing_formals
       _authChanges = authChanges, // ignore: prefer_initializing_formals
       _clock = clock ?? DateTime.now;

  /// The document types the worker accepts (§3.2), uploaded in v1.
  static const uploadableTypes = {
    'application/pdf',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  };

  /// The bucket's limit, 50 MB.
  static const maxBytes = 50 * 1024 * 1024;

  static bool isUploadable(SourceFileRow file) =>
      uploadableTypes.contains(file.mimeType) && file.sizeBytes <= maxBytes;

  final AppDatabase _db;
  final CloudFiles? Function() _cloud;
  final String? Function() _userId;
  final FileUploadSettings _settings;
  final Future<Directory> Function() _downloads;
  final Stream<Object?>? _authChanges;
  final DateTime Function() _clock;
  final Duration retryDelay;
  final Duration maxRetryDelay;

  final _subscriptions = <StreamSubscription<Object?>>[];
  final _stateChanges = StreamController<void>.broadcast();
  final _uploading = <String>{};
  final _failures = <String, int>{};
  final _retryAt = <String, DateTime>{};
  Timer? _retryTimer;
  bool _enabled = true;
  bool _scheduled = false;
  bool _started = false;
  bool _disposed = false;
  Future<void> _running = Future.value();

  /// Completes when the queued work is done (for tests).
  @visibleForTesting
  Future<void> get idle => _running;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    // New or changed files, finished uploads from other devices, and deletions.
    _subscriptions
      ..add(
        _db
            .select(_db.sourceFiles)
            .watch()
            .listen((_) => kick(), onError: _log),
      )
      ..add(
        _settings.watch().listen((enabled) {
          _enabled = enabled;
          _stateChanges.add(null);
          kick();
        }, onError: _log),
      );
    if (_authChanges case final changes?) {
      _subscriptions.add(changes.listen((_) => kick(), onError: _log));
    }
  }

  /// Runs a round soon. Rounds never overlap; a kick during a round runs one more after it.
  void kick() {
    if (_disposed || _scheduled) return;
    _scheduled = true;
    _running = _running.then((_) async {
      _scheduled = false;
      if (_disposed) return;
      try {
        await _round();
      } catch (e, s) {
        debugPrint('Lecture files: $e\n$s');
      }
    });
  }

  Future<void> _round() async {
    final userId = _userId();
    final cloud = _cloud();
    if (userId == null || cloud == null) return;
    await _removeUnused(userId, cloud);
    if (!await _settings.load()) return;

    final pending =
        await (_db.select(_db.sourceFiles)..where(
              (f) =>
                  f.storagePath.isNull() &
                  f.deletedAt.isNull() &
                  f.localPath.isNotNull(),
            ))
            .get();
    final byHash = <String, List<SourceFileRow>>{};
    for (final file in pending.where(isUploadable)) {
      (byHash[file.sha256] ??= []).add(file);
    }
    for (final MapEntry(key: hash, value: files) in byHash.entries) {
      if (_disposed || !await _settings.load()) return;
      final retryAt = _retryAt[hash];
      if (retryAt != null && _clock().isBefore(retryAt)) continue;
      final local = files
          .map((f) => File(f.localPath!))
          .where((f) => f.existsSync())
          .firstOrNull;
      // Moved or deleted: the folder watcher updates the row.
      if (local == null) continue;
      await _upload(cloud, '$userId/$hash', hash, local, files.first.mimeType);
    }
  }

  Future<void> _upload(
    CloudFiles cloud,
    String path,
    String hash,
    File file,
    String mimeType,
  ) async {
    _uploading.add(hash);
    _stateChanges.add(null);
    try {
      if (!await cloud.exists(path)) await cloud.upload(path, file, mimeType);
      final now = _clock().toUtc();
      await (_db.update(_db.sourceFiles)..where(
            (f) =>
                f.sha256.equals(hash) &
                f.storagePath.isNull() &
                f.deletedAt.isNull(),
          ))
          .write(
            SourceFilesCompanion(
              storagePath: Value(path),
              storedAt: Value(now),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
      _failures.remove(hash);
      _retryAt.remove(hash);
    } catch (e) {
      final failures = _failures[hash] = (_failures[hash] ?? 0) + 1;
      final wait = Duration(
        milliseconds: min(
          retryDelay.inMilliseconds * pow(2, failures - 1).toInt(),
          maxRetryDelay.inMilliseconds,
        ),
      );
      _retryAt[hash] = _clock().add(wait);
      _scheduleRetry(wait);
      debugPrint('Lecture files: upload of $path failed ($failures): $e');
    } finally {
      _uploading.remove(hash);
      _stateChanges.add(null);
    }
  }

  void _scheduleRetry(Duration wait) {
    if (_disposed) return;
    final active = _retryTimer;
    // An earlier retry runs the round anyway.
    if (active != null && active.isActive) return;
    _retryTimer = Timer(wait, kick);
  }

  /// Deletes cloud copies no live source file uses any more, then clears their path on the
  /// deleted rows so they are not looked at again.
  Future<void> _removeUnused(String userId, CloudFiles cloud) async {
    final deleted = await (_db.select(
      _db.sourceFiles,
    )..where((f) => f.deletedAt.isNotNull() & f.storagePath.isNotNull())).get();
    final paths = {
      for (final f in deleted)
        if (f.storagePath!.startsWith('$userId/')) f.storagePath!: f.sha256,
    };
    for (final MapEntry(key: path, value: hash) in paths.entries) {
      final stillUsed =
          await (_db.select(_db.sourceFiles)
                ..where((f) => f.sha256.equals(hash) & f.deletedAt.isNull())
                ..limit(1))
              .getSingleOrNull();
      try {
        if (stillUsed == null) await cloud.remove([path]);
        final now = _clock().toUtc();
        await (_db.update(_db.sourceFiles)..where(
              (f) => f.storagePath.equals(path) & f.deletedAt.isNotNull(),
            ))
            .write(
              SourceFilesCompanion(
                storagePath: const Value(null),
                storedAt: const Value(null),
                updatedAt: Value(now),
                dirty: const Value(true),
              ),
            );
      } catch (e) {
        debugPrint('Lecture files: could not delete $path: $e');
      }
    }
  }

  /// Where a source file is, now and after every change.
  Stream<CloudFileState> watchState(String sourceFileId) {
    late final StreamController<CloudFileState> controller;
    final subscriptions = <StreamSubscription<Object?>>[];
    SourceFileRow? row;
    var loaded = false;
    CloudFileState? last;
    void emit() {
      if (!loaded) return;
      final state = stateOf(row);
      if (state != last && !controller.isClosed) controller.add(last = state);
    }

    controller = StreamController(
      onListen: () {
        subscriptions
          ..add(
            (_db.select(_db.sourceFiles)
                  ..where((f) => f.id.equals(sourceFileId)))
                .watchSingleOrNull()
                .listen((r) {
                  row = r;
                  loaded = true;
                  emit();
                }, onError: controller.addError),
          )
          ..add(_stateChanges.stream.listen((_) => emit()));
      },
      onCancel: () async {
        for (final s in subscriptions) {
          await s.cancel();
        }
      },
    );
    return controller.stream;
  }

  /// The state of [file] right now; null or deleted counts as [CloudFileState.notOnThisDevice].
  @visibleForTesting
  CloudFileState stateOf(SourceFileRow? file) {
    if (file == null || file.deletedAt != null) {
      return CloudFileState.notOnThisDevice;
    }
    if (file.storagePath != null) return CloudFileState.inCloud;
    if (!isUploadable(file)) return CloudFileState.notUploadable;
    if (file.localPath == null) return CloudFileState.notOnThisDevice;
    if (_uploading.contains(file.sha256)) return CloudFileState.uploading;
    if (_failures.containsKey(file.sha256)) return CloudFileState.failed;
    if (!_enabled) return CloudFileState.onlyOnThisDevice;
    return CloudFileState.waiting;
  }

  /// A local path to a lecture's file: a copy on this device if there is one, else the cloud
  /// copy, downloaded into the app's data folder (removed by the sign-out wipe). Throws
  /// [FileOpenException].
  Future<String> openLectureFile(String lectureId) async {
    final files =
        await (_db.select(_db.sourceFiles)..where(
              (f) => f.lectureId.equals(lectureId) & f.deletedAt.isNull(),
            ))
            .get();
    if (files.isEmpty) throw const FileOpenException(FileOpenError.deleted);
    for (final f in files) {
      final path = f.localPath;
      if (path != null && File(path).existsSync()) return path;
    }
    final stored = files.where((f) => f.storagePath != null).firstOrNull;
    if (stored == null) throw const FileOpenException(FileOpenError.notInCloud);
    final cloud = _cloud();
    if (cloud == null || _userId() == null) {
      throw const FileOpenException(FileOpenError.signedOut);
    }
    final dir = await _downloads();
    final dot = stored.fileName.lastIndexOf('.');
    final extension = dot < 0 ? '' : stored.fileName.substring(dot);
    final target = File(
      '${dir.path}${Platform.pathSeparator}${stored.sha256}$extension',
    );
    if (target.existsSync() && target.lengthSync() == stored.sizeBytes) {
      return target.path;
    }
    try {
      await cloud.download(stored.storagePath!, target);
    } catch (e) {
      debugPrint('Lecture files: download of ${stored.storagePath} failed: $e');
      throw const FileOpenException(FileOpenError.offline);
    }
    return target.path;
  }

  Future<void> dispose() async {
    _disposed = true;
    _retryTimer?.cancel();
    for (final s in _subscriptions) {
      await s.cancel();
    }
    await _running;
    await _stateChanges.close();
  }

  static void _log(Object e) => debugPrint('Lecture files: $e');

  /// Folder of downloaded cloud copies; the sign-out wipe deletes it.
  static Future<Directory> defaultDownloads() async => Directory(
    '${(await getApplicationSupportDirectory()).path}'
    '${Platform.pathSeparator}lecture_files',
  );
}

/// The per-device "Upload lecture files to the cloud" switch, for the Settings screen.
final fileUploadSettingsProvider = Provider<FileUploadSettings>((ref) {
  final settings = FileUploadSettings();
  ref.onDispose(settings.dispose);
  return settings;
});

/// The uploader; started in `main.dart`. For screens: `watchState(sourceFileId)` for the
/// marker and `openLectureFile(lectureId)` for "Open file".
final lectureFileUploaderProvider = Provider<LectureFileUploader>((ref) {
  final client = ref.watch(supabaseClientProvider);
  final uploader = LectureFileUploader(
    db: ref.watch(appDatabaseProvider),
    cloud: () => client == null ? null : SupabaseCloudFiles(client.storage),
    userId: () => client?.auth.currentUser?.id,
    settings: ref.watch(fileUploadSettingsProvider),
    downloads: LectureFileUploader.defaultDownloads,
    authChanges: client?.auth.onAuthStateChange,
  )..start();
  ref.onDispose(uploader.dispose);
  return uploader;
});
