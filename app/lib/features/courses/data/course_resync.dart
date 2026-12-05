import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/models/course.dart';
import '../../../core/sync/resync.dart';

export '../../../core/sync/resync.dart' show ResyncProblem, ResyncResult;

/// "Resync" for a course or one lecture (#143), on the core ResyncService.
abstract interface class CourseResync {
  /// Whether [course] has a source to check (a folder or Moodle).
  bool canResync(Course course);

  Future<ResyncResult> resyncCourse(String courseId);

  Future<ResyncResult> resyncLecture(String lectureId);
}

class _ServiceResync implements CourseResync {
  _ServiceResync(this._ref);

  final Ref _ref;

  @override
  bool canResync(Course course) =>
      course.source == CourseSource.folder ||
      course.source == CourseSource.moodle;

  @override
  Future<ResyncResult> resyncCourse(String courseId) =>
      _ref.read(resyncServiceProvider).resyncCourse(courseId);

  @override
  Future<ResyncResult> resyncLecture(String lectureId) =>
      _ref.read(resyncServiceProvider).resyncLecture(lectureId);
}

/// Null in demo mode: there are no sources to check, and resyncing would
/// start the folder watcher and Moodle sync.
final courseResyncProvider = Provider<CourseResync?>((ref) {
  if (AppConfig.fromEnvironment().demoData) return null;
  return _ServiceResync(ref);
});

/// What the student reads after a resync.
String resyncMessage(ResyncResult r, {required bool lecture}) {
  final found = [
    switch (r.newLectures) {
      0 => null,
      1 => '1 new lecture found',
      final n => '$n new lectures found',
    },
    switch (r.updatedLectures) {
      0 => null,
      1 => '1 lecture changed, processing again',
      final n => '$n lectures changed, processing again',
    },
    if (r.retried) 'Processing again',
  ].nonNulls.toList();
  final problem = switch (r.problem) {
    null => null,
    ResyncProblem.notFound =>
      lecture
          ? 'This lecture no longer exists.'
          : 'This course no longer exists.',
    ResyncProblem.notOnThisDevice =>
      lecture
          ? "This lecture's file is on another computer."
          : 'This folder is on another computer. Add it in Sources to '
                'resync here.',
    ResyncProblem.fileMissing =>
      'Folder or file not found. It may have been moved or deleted.',
    ResyncProblem.moodleNotConnected => 'Connect Moodle in Sources first.',
    ResyncProblem.moodleSignIn => 'Sign in to Moodle again in Sources.',
    ResyncProblem.moodleOffline =>
      'No connection to Moodle. Check your internet and try again.',
    ResyncProblem.moodleFailed =>
      'Moodle could not be checked. Try again later.',
    ResyncProblem.cloudFailed =>
      'Could not sync with your account; it will try again by itself.',
    ResyncProblem.failed => 'Could not resync. Try again.',
  };
  if (found.isEmpty) {
    return problem ?? 'Up to date.';
  }
  return ['${found.join('. ')}.', ?problem].join(' ');
}
