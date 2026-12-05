import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/models/course.dart';
import '../../../core/moodle/moodle_account.dart';
import '../../../core/moodle/moodle_sync.dart';
import '../../../core/sync/sync_providers.dart';
import '../../../core/watcher/folder_watcher.dart';
import '../../sources/data/moodle_url.dart';
import 'courses_providers.dart';

/// What a resync found (#143): the new lectures of this course, or why it
/// could not look.
class ResyncResult {
  const ResyncResult({this.newLectures = 0, this.problem});

  final int newLectures;

  /// User-facing reason the source could not be checked.
  final String? problem;

  String get message =>
      problem ??
      switch (newLectures) {
        <= 0 => 'Up to date.',
        1 => '1 new lecture found.',
        final n => '$n new lectures found.',
      };
}

/// Looks for new files of one course right away, then syncs.
abstract interface class CourseResync {
  /// Whether [course] has a source to check (a folder or Moodle).
  bool canResync(Course course);

  Future<ResyncResult> resync(Course course);
}

class AppCourseResync implements CourseResync {
  AppCourseResync({
    required this.countLectures,
    required this.scanFolder,
    required this.folderExists,
    required this.moodleSignedIn,
    required this.syncMoodle,
    required this.syncCloud,
  });

  final Future<int> Function(String courseId) countLectures;
  final Future<int> Function(String courseId) scanFolder;
  final bool Function(String path) folderExists;
  final Future<bool> Function() moodleSignedIn;
  final Future<MoodleSyncResult> Function() syncMoodle;

  /// Supabase sync; a no-op when signed out. Never throws (it retries by
  /// itself).
  final Future<void> Function() syncCloud;

  @override
  bool canResync(Course course) =>
      course.source == CourseSource.folder ||
      course.source == CourseSource.moodle;

  @override
  Future<ResyncResult> resync(Course course) async {
    final before = await countLectures(course.id);
    switch (course.source) {
      case CourseSource.folder:
        final folder = course.folderPath;
        if (folder == null) {
          return const ResyncResult(
            problem:
                'This course has no folder on this PC. Add it again in '
                'Sources.',
          );
        }
        if (!folderExists(folder)) {
          return ResyncResult(problem: 'Folder not found: $folder');
        }
        await scanFolder(course.id);
      case CourseSource.moodle:
        if (!await moodleSignedIn()) {
          return const ResyncResult(
            problem: 'Moodle: sign in again in Sources.',
          );
        }
        final result = await syncMoodle();
        if (result.error case final error?) {
          return ResyncResult(problem: 'Moodle: ${moodleErrorMessage(error)}');
        }
      case CourseSource.manual:
        return const ResyncResult();
    }
    await syncCloud();
    final after = await countLectures(course.id);
    return ResyncResult(newLectures: after - before);
  }
}

/// Null in demo mode: there are no sources to check, and reading the
/// watcher or Moodle sync would start them.
final courseResyncProvider = Provider<CourseResync?>((ref) {
  if (AppConfig.fromEnvironment().demoData) return null;
  return AppCourseResync(
    countLectures: (id) async =>
        (await ref.read(coursesRepositoryProvider).watchLectures(id).first)
            .length,
    scanFolder: (id) => ref.read(folderWatcherProvider).scanFolder(id),
    folderExists: (path) => Directory(path).existsSync(),
    moodleSignedIn: () async =>
        await ref.read(moodleAccountServiceProvider).account() != null,
    syncMoodle: () => ref.read(moodleSyncControllerProvider).syncNow(),
    syncCloud: () async => ref.read(syncControllerProvider)?.syncNow(),
  );
});
