import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/watcher/lecture_retry.dart';
import '../../../core/watcher/upload_queue.dart';

/// The AI-limit pause (#127), or null. Read only when the upload queue is
/// already running (the app starts it at launch): reading it must never
/// start the queue, e.g. in demo mode.
final lecturePauseProvider = Provider<QueuePause?>((ref) {
  if (!ref.watch(lectureUploadQueueProvider.exists)) return null;
  return ref.watch(processingPauseProvider).value;
});

/// Clock for "resumes in 3 h"; tests override it.
final pauseClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Retry and prioritize, for the lecture screens.
abstract interface class LectureActions {
  /// Sends a failed lecture to processing again. False when it was not
  /// failed (anymore).
  Future<bool> retry(String lectureId);

  /// Retries every failed lecture of a course. Returns how many.
  Future<int> retryFailed(String courseId);

  /// Puts an unprocessed lecture first in the queue (the student opened it).
  void prioritize(String lectureId);
}

class _QueueLectureActions implements LectureActions {
  _QueueLectureActions(this._ref);

  final Ref _ref;

  @override
  Future<bool> retry(String lectureId) =>
      _ref.read(lectureRetryProvider).retryLecture(lectureId);

  @override
  Future<int> retryFailed(String courseId) =>
      _ref.read(lectureRetryProvider).retryFailed(courseId);

  @override
  void prioritize(String lectureId) {
    if (_ref.read(lectureUploadQueueProvider.exists)) {
      _ref.read(lectureUploadQueueProvider).prioritize(lectureId);
    }
  }
}

final lectureActionsProvider = Provider<LectureActions>(
  _QueueLectureActions.new,
);

String _clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "10:00", "tomorrow 09:00" or "Wed 09:00" (local time).
String resumeTime(DateTime until, DateTime now) {
  final day = DateTime(until.year, until.month, until.day);
  final today = DateTime(now.year, now.month, now.day);
  final days = day.difference(today).inHours ~/ 24;
  return switch (days) {
    <= 0 => _clock(until),
    1 => 'tomorrow ${_clock(until)}',
    _ => '${_weekdays[until.weekday - 1]} ${_clock(until)}',
  };
}

/// "in 3 h", "in 45 min", "in a minute".
String resumeIn(DateTime until, DateTime now) {
  final minutes = (until.difference(now).inSeconds / 60).ceil();
  if (minutes <= 1) return 'in a minute';
  if (minutes < 60) return 'in $minutes min';
  final hours = (minutes / 60).round();
  return 'in $hours h';
}

/// The banner text.
String pauseMessage(QueuePause pause, DateTime now) => switch (pause.reason) {
  QuotaError.daily =>
    'Daily AI limit reached. New lectures will be processed from '
        '${resumeTime(pause.until, now)} (${resumeIn(pause.until, now)}). '
        'Your ready lectures still work.',
  QuotaError.shortTerm =>
    'AI is busy, processing resumes in a few minutes. Your ready lectures '
        'still work.',
};

/// The badge text of a lecture waiting for the pause to end.
String pauseBadge(QueuePause pause, DateTime now) => switch (pause.reason) {
  QuotaError.daily =>
    'Waiting: AI limit, resumes ${resumeTime(pause.until, now)}',
  QuotaError.shortTerm => 'Waiting: AI busy, resumes in a few minutes',
};
