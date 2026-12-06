import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../features/sources/data/moodle_auth.dart';
import '../db/database.dart';
import '../watcher/lecture_files.dart';
import '../watcher/processing_selection.dart';
import 'moodle_account.dart';
import 'moodle_client.dart';

class MoodleSyncResult {
  const MoodleSyncResult({
    this.courses = 0,
    this.newLectures = 0,
    this.updated = 0,
    this.error,
  });

  /// Moodle courses seen.
  final int courses;
  final int newLectures;

  /// Files that changed on Moodle and will be processed again.
  final int updated;

  /// Why the sync stopped early, if it did.
  final MoodleErrorCode? error;
}

/// Brings Moodle courses and their lecture files into the app (issue #16).
///
/// - Every enrolled Moodle course is an app course (`source = moodle`, `moodle_site_url`,
///   `moodle_course_id`). Course names are taken once; the user may rename them.
/// - Lecture files (contracts §3.2) are downloaded to the app's data folder and become a
///   `source_files` row (`origin = moodle`, `moodle_file_url` without the token, local-only
///   `local_path`) and a `pending` lecture, so the upload queue (#14) processes them.
/// - Only new files are downloaded: a file whose URL and modification time are already known is
///   skipped without a request. A changed file is downloaded again and its lecture goes back to
///   `pending`. A file with the same SHA-256 as one already in the course is not a second
///   lecture.
class MoodleSyncService {
  MoodleSyncService(
    this._db,
    this._accounts, {
    MoodleClient Function(String siteUrl)? client,
    Future<Directory> Function()? downloadDirectory,
    this.outputLanguage = 'en',
    DateTime Function()? clock,
    Random? random,
    Future<bool> Function(String courseId)? isChosen,
  }) : _isChosen = isChosen, // ignore: prefer_initializing_formals
       _client = client ?? MoodleClient.new,
       _downloadDirectory = downloadDirectory ?? defaultDirectory,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  final AppDatabase _db;
  final MoodleAccountService _accounts;
  final MoodleClient Function(String siteUrl) _client;
  final Future<Directory> Function() _downloadDirectory;
  final DateTime Function() _clock;
  final Random _random;

  /// Whether the student chose a course for processing (#90). In a chosen course, the regular
  /// sync downloads files that are missing on this device and still waiting to be processed
  /// (#266); otherwise only the course's Resync does.
  final Future<bool> Function(String courseId)? _isChosen;

  /// Language of new lectures' notes. There is no user setting yet.
  final String outputLanguage;

  Future<MoodleSyncResult>? _running;

  /// Runs one sync at a time, so a full sync and a course resync cannot import the same file
  /// twice (#143).
  Future<void> _lock = Future.value();

  Future<T> _exclusive<T>(Future<T> Function() work) {
    final result = _lock.then((_) => work());
    _lock = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Where downloaded Moodle files are kept: `<app support>/moodle`.
  static Future<Directory> defaultDirectory() async => Directory(
    '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}moodle',
  );

  /// Syncs once. Concurrent calls share the same run. Never throws.
  Future<MoodleSyncResult> syncOnce() =>
      _running ??= _exclusive(_sync).whenComplete(() => _running = null);

  /// Syncs one app course now, e.g. for a "Resync" button (#143). With [fileUrl], only that
  /// Moodle file. With [fetchMissing], a known file whose local copy is missing (e.g. it was
  /// found on another device) is downloaded even though Moodle reports no change.
  ///
  /// Returns `courses: 0` when the course is not a Moodle course of the connected account, or
  /// no account is connected. Never throws.
  Future<MoodleSyncResult> syncCourse(
    String courseId, {
    String? fileUrl,
    bool fetchMissing = false,
  }) => _exclusive(() async {
    final account = await _accounts.account();
    if (account == null) return const MoodleSyncResult();
    if (!await _accounts.ensureLinked()) return _taken;
    final moodleCourseId = await _moodleCourseOf(courseId, account.siteUrl);
    if (moodleCourseId == null) return const MoodleSyncResult();
    final counts = _Counts()..courses = 1;
    try {
      await _syncCourseFiles(
        _client(account.siteUrl),
        account.token,
        courseId,
        moodleCourseId,
        await _downloadDirectory(),
        counts,
        fileUrl: fileUrl,
        missing: fetchMissing ? _Missing.all : _Missing.skip,
      );
      return counts.result();
    } on MoodleException catch (e) {
      debugPrint('Moodle course sync stopped: $e');
      return counts.result(e.code);
    } catch (e, s) {
      debugPrint('Moodle course sync failed: $e\n$s');
      return counts.result(MoodleErrorCode.unknown);
    }
  });

  /// Another Sparq account has this Moodle account (contracts §2.18): nothing is synced.
  static const _taken = MoodleSyncResult(error: MoodleErrorCode.accountTaken);

  Future<MoodleSyncResult> _sync() async {
    final account = await _accounts.account();
    if (account == null) return const MoodleSyncResult();
    if (!await _accounts.ensureLinked()) return _taken;
    final client = _client(account.siteUrl);
    final counts = _Counts();
    try {
      final remote = await client.courses(account.token, account.userId);
      final root = await _downloadDirectory();
      for (final course in remote) {
        counts.courses++;
        final courseId = await _appCourse(account.siteUrl, course);
        // Removed from its course by the student (#140): not imported again.
        if (courseId == null) {
          counts.courses--;
          continue;
        }
        final chosen = await _isChosen?.call(courseId) ?? false;
        await _syncCourseFiles(
          client,
          account.token,
          courseId,
          course.id,
          root,
          counts,
          missing: chosen ? _Missing.waiting : _Missing.skip,
        );
      }
      return counts.result();
    } on MoodleException catch (e) {
      debugPrint('Moodle sync stopped: $e');
      return counts.result(e.code);
    } catch (e, s) {
      debugPrint('Moodle sync failed: $e\n$s');
      return counts.result(MoodleErrorCode.unknown);
    }
  }

  /// Downloads the lecture files of one Moodle course into app course [courseId].
  Future<void> _syncCourseFiles(
    MoodleClient client,
    String token,
    String courseId,
    int moodleCourseId,
    Directory root,
    _Counts counts, {
    String? fileUrl,
    _Missing missing = _Missing.skip,
  }) async {
    final files = await client.courseFiles(token, moodleCourseId);
    for (final file in files) {
      if (fileUrl != null && file.fileUrl != fileUrl) continue;
      final mime = lectureMimeType(file.fileName);
      if (mime == null || file.size > maxSizeBytes(mime)) continue;
      final _Outcome outcome;
      try {
        outcome = await _syncFile(
          client,
          token,
          courseId,
          file,
          mime,
          Directory('${root.path}${Platform.pathSeparator}$courseId'),
          missing: missing,
        );
      } on MoodleException catch (e) {
        // A bad token or no connection stops the sync; one broken file does not.
        if (e.code == MoodleErrorCode.invalidLogin ||
            e.code == MoodleErrorCode.network) {
          rethrow;
        }
        debugPrint('Moodle: skipping ${file.fileName}: $e');
        continue;
      } on FileSystemException catch (e) {
        debugPrint('Moodle: cannot save ${file.fileName}: $e');
        continue;
      }
      if (outcome == _Outcome.created) counts.newLectures++;
      if (outcome == _Outcome.updated) counts.updated++;
    }
  }

  /// Whether a known file that is not on this device is downloaded again.
  Future<bool> _fetch(SourceFileRow known, _Missing missing) async {
    switch (missing) {
      case _Missing.skip:
        return false;
      case _Missing.all:
        return true;
      case _Missing.waiting:
        // A cloud copy is enough to process it (#188); a processed lecture needs no file.
        if (known.storagePath != null) return false;
        final waiting =
            await (_db.select(_db.lectures)
                  ..where(
                    (l) =>
                        l.sourceFileId.equals(known.id) &
                        l.status.equals('pending') &
                        l.deletedAt.isNull(),
                  )
                  ..limit(1))
                .getSingleOrNull();
        return waiting != null;
    }
  }

  /// The Moodle course id behind app course [courseId] on [siteUrl]: its live Moodle source
  /// (also after a merge into a folder course, #140), else the course's own Moodle fields
  /// unless the student removed that Moodle course from it. Null: nothing to fetch.
  Future<int?> _moodleCourseOf(String courseId, String siteUrl) async {
    final live =
        await (_db.select(_db.courseSources)
              ..where(
                (s) =>
                    s.courseId.equals(courseId) &
                    s.kind.equals('moodle') &
                    s.moodleSiteUrl.equals(siteUrl) &
                    s.deletedAt.isNull(),
              )
              ..limit(1))
            .getSingleOrNull();
    if (live != null) return live.moodleCourseId;
    final course =
        await (_db.select(_db.courses)..where(
              (c) =>
                  c.id.equals(courseId) &
                  c.deletedAt.isNull() &
                  c.source.equals('moodle') &
                  c.moodleSiteUrl.equals(siteUrl),
            ))
            .getSingleOrNull();
    final id = course?.moodleCourseId;
    if (id == null) return null;
    final removed =
        await (_db.select(_db.courseSources)
              ..where(
                (s) =>
                    s.kind.equals('moodle') &
                    s.moodleSiteUrl.equals(siteUrl) &
                    s.moodleCourseId.equals(id) &
                    s.deletedAt.isNotNull(),
              )
              ..limit(1))
            .getSingleOrNull();
    return removed == null ? id : null;
  }

  /// The app course for a Moodle course, created on first sight. Null when the student
  /// removed this Moodle course from its course (a deleted Moodle source and no live one).
  Future<String?> _appCourse(String siteUrl, MoodleCourse course) async {
    // Its live Moodle source first (contracts §2.13): after a merge (#140) the Moodle course
    // belongs to a course that may have been created from a folder.
    final source =
        await (_db.select(_db.courseSources).join([
                innerJoin(
                  _db.courses,
                  _db.courses.id.equalsExp(_db.courseSources.courseId),
                ),
              ])
              ..where(
                _db.courseSources.kind.equals('moodle') &
                    _db.courseSources.moodleSiteUrl.equals(siteUrl) &
                    _db.courseSources.moodleCourseId.equals(course.id) &
                    _db.courseSources.deletedAt.isNull() &
                    _db.courses.deletedAt.isNull(),
              )
              ..limit(1))
            .getSingleOrNull();
    if (source != null) return source.readTable(_db.courses).id;
    final removed =
        await (_db.select(_db.courseSources)
              ..where(
                (s) =>
                    s.kind.equals('moodle') &
                    s.moodleSiteUrl.equals(siteUrl) &
                    s.moodleCourseId.equals(course.id) &
                    s.deletedAt.isNotNull(),
              )
              ..limit(1))
            .getSingleOrNull();
    if (removed != null) return null;
    final existing =
        await (_db.select(_db.courses)
              ..where(
                (c) =>
                    c.source.equals('moodle') &
                    c.moodleSiteUrl.equals(siteUrl) &
                    c.moodleCourseId.equals(course.id) &
                    c.deletedAt.isNull(),
              )
              ..limit(1))
            .getSingleOrNull();
    if (existing != null) return existing.id;
    final id = _uuid();
    final now = _now;
    await _db
        .into(_db.courses)
        .insert(
          CoursesCompanion.insert(
            id: id,
            name: course.fullName,
            code: Value(course.shortName),
            source: 'moodle',
            moodleSiteUrl: Value(siteUrl),
            moodleCourseId: Value(course.id),
            createdAt: Value(now),
            updatedAt: Value(now),
            dirty: const Value(true),
          ),
        );
    return id;
  }

  Future<_Outcome> _syncFile(
    MoodleClient client,
    String token,
    String courseId,
    MoodleFile file,
    String mime,
    Directory folder, {
    _Missing missing = _Missing.skip,
  }) async {
    final known =
        await (_db.select(_db.sourceFiles)
              ..where(
                (s) =>
                    s.courseId.equals(courseId) &
                    s.moodleFileUrl.equals(file.fileUrl) &
                    s.deletedAt.isNull(),
              )
              ..limit(1))
            .getSingleOrNull();
    if (known != null && _sameTime(known.fileModifiedAt, file.modified)) {
      final local = known.localPath;
      final notHere = local == null || !File(local).existsSync();
      if (!notHere || !await _fetch(known, missing)) {
        return _Outcome.unchanged; // no request at all
      }
    }

    final target = File(
      '${folder.path}${Platform.pathSeparator}${file.moduleId ?? 0}_${_safeName(file.fileName)}',
    );
    await client.download(token, file.fileUrl, target);
    final size = await target.length();
    final hash = (await sha256.bind(target.openRead()).first).toString();
    final now = _now;

    return _db.transaction(() async {
      if (known != null) {
        final changed = known.sha256 != hash;
        await (_db.update(
          _db.sourceFiles,
        )..where((s) => s.id.equals(known.id))).write(
          SourceFilesCompanion(
            sha256: Value(hash),
            sizeBytes: Value(size),
            fileModifiedAt: Value(file.modified),
            fileName: Value(file.fileName),
            localPath: Value(target.path),
            updatedAt: Value(now),
            dirty: const Value(true),
          ),
        );
        if (changed && known.lectureId != null) {
          await (_db.update(
            _db.lectures,
          )..where((l) => l.id.equals(known.lectureId!))).write(
            LecturesCompanion(
              status: const Value('pending'),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
          return _Outcome.updated;
        }
        return _Outcome.unchanged;
      }

      final duplicate =
          await (_db.select(_db.sourceFiles)
                ..where(
                  (s) =>
                      s.courseId.equals(courseId) &
                      s.sha256.equals(hash) &
                      s.deletedAt.isNull(),
                )
                ..limit(1))
              .getSingleOrNull();
      if (duplicate != null) {
        // The same file uploaded twice on Moodle (or also found in a watched folder): its own
        // source file on the existing lecture (contracts §2.2, #140), so the next sync finds
        // it by its Moodle URL instead of downloading it again. No second copy on disk.
        if (await target.exists()) await target.delete();
        await _db
            .into(_db.sourceFiles)
            .insert(
              SourceFilesCompanion.insert(
                id: _uuid(),
                courseId: courseId,
                lectureId: Value(duplicate.lectureId),
                origin: 'moodle',
                fileName: file.fileName,
                mimeType: mime,
                sizeBytes: size,
                sha256: hash,
                moodleFileUrl: Value(file.fileUrl),
                storagePath: Value(duplicate.storagePath),
                storedAt: Value(duplicate.storedAt),
                fileModifiedAt: file.modified,
                createdAt: Value(now),
                updatedAt: Value(now),
                dirty: const Value(true),
              ),
            );
        return _Outcome.unchanged;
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
              origin: 'moodle',
              fileName: file.fileName,
              mimeType: mime,
              sizeBytes: size,
              sha256: hash,
              localPath: Value(target.path),
              moodleFileUrl: Value(file.fileUrl),
              fileModifiedAt: file.modified,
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
              title: file.fileName,
              orderIndex: Value(maxOrder == null ? 0 : maxOrder + 1),
              status: const Value('pending'),
              outputLanguage: outputLanguage,
              createdAt: Value(now),
              updatedAt: Value(now),
              dirty: const Value(true),
            ),
          );
      return _Outcome.created;
    });
  }

  DateTime get _now => _clock().toUtc();

  static bool _sameTime(DateTime a, DateTime b) =>
      a.difference(b).inMilliseconds.abs() < 1000;

  /// File names from Moodle may contain characters Windows does not allow.
  static String _safeName(String name) {
    final safe = name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_').trim();
    return safe.isEmpty ? 'file' : safe;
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

/// Which known files that are missing on this device a sync downloads again.
enum _Missing {
  /// None: Moodle reports no change, so nothing is requested.
  skip,

  /// Those with no cloud copy whose lecture still waits to be processed.
  waiting,

  /// All of them (a Resync).
  all,
}

enum _Outcome { created, updated, unchanged }

class _Counts {
  int courses = 0;
  int newLectures = 0;
  int updated = 0;

  MoodleSyncResult result([MoodleErrorCode? error]) => MoodleSyncResult(
    courses: courses,
    newLectures: newLectures,
    updated: updated,
    error: error,
  );
}

/// Syncs Moodle after every sign-in and then every [interval].
class MoodleSyncController {
  MoodleSyncController(
    this._sync,
    this._accounts, {
    this.interval = const Duration(minutes: 30),
  });

  final MoodleSyncService _sync;
  final MoodleAccountService _accounts;
  final Duration interval;
  final _results = StreamController<MoodleSyncResult>.broadcast();
  StreamSubscription<MoodleConnection?>? _sub;
  Timer? _timer;

  Stream<MoodleSyncResult> get results => _results.stream;

  void start() {
    if (_timer != null) return;
    _sub = _accounts.changes.listen((c) {
      if (c != null) unawaited(syncNow());
    });
    _timer = Timer.periodic(interval, (_) => unawaited(syncNow()));
    unawaited(syncNow());
  }

  Future<MoodleSyncResult> syncNow() async {
    final result = await _sync.syncOnce();
    if (!_results.isClosed) _results.add(result);
    return result;
  }

  /// One course (or one file of it) now; see [MoodleSyncService.syncCourse].
  Future<MoodleSyncResult> syncCourse(
    String courseId, {
    String? fileUrl,
    bool fetchMissing = false,
  }) =>
      _sync.syncCourse(courseId, fileUrl: fileUrl, fetchMissing: fetchMissing);

  Future<void> dispose() async {
    _timer?.cancel();
    await _sub?.cancel();
    await _results.close();
  }
}

/// Moodle sync, started when first read. Read it at app start.
final moodleSyncControllerProvider = Provider<MoodleSyncController>((ref) {
  final accounts = ref.watch(moodleAccountServiceProvider);
  final selection = ref.watch(processingSelectionProvider);
  final controller = MoodleSyncController(
    MoodleSyncService(
      ref.watch(appDatabaseProvider),
      accounts,
      isChosen: selection.isChosen,
    ),
    accounts,
  )..start();
  ref.onDispose(controller.dispose);
  return controller;
});
