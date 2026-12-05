import '../../../core/onboarding/subject_matcher.dart';
import '../../sources/data/watched_folders.dart';

/// The "find it" and "start it" steps of onboarding (#79).
abstract interface class CourseSetup {
  /// Courses and synced folders matching what the student typed, best first.
  Future<List<CourseMatch>> find(String subject);

  /// Makes [match] a course whose lectures are processed, and returns its
  /// id: watches a synced folder, or chooses a Moodle course for processing.
  /// Throws [FolderException] when a folder cannot be watched.
  Future<String> start(MatchCandidate match);

  /// Fallback when nothing matched: watch a folder the student picked.
  /// Throws [FolderSplitException] when the folder holds several synced Teams
  /// libraries, which each became their own course.
  Future<String> startFolder(String path);
}

/// The picked folder held several synced Teams libraries, and each became its
/// own course instead of one course for the folder (#148).
class FolderSplitException implements Exception {
  const FolderSplitException(this.courseCount);

  final int courseCount;

  String get message => courseCount == 1
      ? 'Added 1 course from this folder. Pick it to start.'
      : 'Added $courseCount courses from this folder, one per Teams library. '
            'Pick the one to start.';

  @override
  String toString() => 'FolderSplitException($courseCount)';
}

/// [CourseSetup] on the course finder (#95), the folder watcher (#14) and
/// the Moodle processing choice (#90).
class AppCourseSetup implements CourseSetup {
  AppCourseSetup({
    required this.finder,
    required this.folders,
    required this.processMoodleCourse,
  });

  final Future<List<CourseMatch>> Function(String subject) finder;
  final WatchedFoldersService folders;

  /// Starts processing a Moodle course's lectures.
  final Future<void> Function(String courseId) processMoodleCourse;

  @override
  Future<List<CourseMatch>> find(String subject) => finder(subject);

  @override
  Future<String> start(MatchCandidate match) async {
    switch (match.source) {
      case MatchSource.moodle:
        final id = match.courseId!;
        await processMoodleCourse(id);
        return id;
      case MatchSource.folder:
        return match.courseId!;
      case MatchSource.syncedFolder:
        return startFolder(match.path!);
    }
  }

  @override
  Future<String> startFolder(String path) async {
    try {
      await folders.addFolder(path);
    } on FolderException catch (e) {
      // Already watched (e.g. added on another screen meanwhile): use it.
      if (e.code != FolderErrorCode.alreadyWatched) rethrow;
    }
    final key = normalizeFolderPath(path).toLowerCase();
    final watched = await folders.watchFolders().first;
    for (final f in watched) {
      if (f.path.toLowerCase() == key) return f.id;
    }
    // A folder of synced Teams libraries becomes one course per library.
    final inside = watched.where((f) {
      final p = f.path.toLowerCase();
      return p.startsWith('$key\\') || p.startsWith('$key/');
    }).length;
    if (inside > 0) throw FolderSplitException(inside);
    throw const FolderException(FolderErrorCode.unknown);
  }
}
