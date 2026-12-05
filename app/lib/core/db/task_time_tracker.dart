import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'database.dart';

/// A study screen whose active time counts towards a plan task (contracts §2.12
/// `actual_minutes`, issue #174).
enum StudyActivity {
  /// The lecture's notes: `learn_lecture` tasks.
  notes,

  /// The flashcard review: `review_cards` tasks.
  flashcards,

  /// A quiz: `quiz` tasks of the lecture, or for a whole course the `mock_exam` and course
  /// quiz tasks.
  quiz,
}

/// Inputs further apart than this are a pause, not study time (§2.12).
const idleLimit = Duration(minutes: 5);

/// `actual_minutes` is capped at this many times `estimated_minutes` (§2.12).
const actualMinutesCap = 4;

/// Measures active time on study screens and adds it to the matching plan task's
/// `actual_minutes` (contracts §2.12, issue #174).
///
/// For a screen: call [start] when it opens, [StudyTimer.touch] on every input (key, click,
/// scroll, card flip, answer) and [StudyTimer.stop] when it closes or the app goes to the
/// background. Time between two inputs counts when they are at most [idleLimit] apart; a
/// longer gap counts nothing.
///
/// Which task gets the time, when it is written: of the course's live plan, the earliest
/// unfinished task of the activity's type (and lecture), on any date, so studying ahead
/// counts too; when there is none, the one ticked off last today (time spent just after
/// ticking it off). No matching task: the time is dropped. Whole minutes are written once a
/// minute while studying, the rest (rounded) at [StudyTimer.stop], so a crash loses at most a
/// minute.
class TaskTimeTracker {
  TaskTimeTracker(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// Starts timing [activity] for a course (and lecture: notes and lecture quizzes).
  StudyTimer start(
    StudyActivity activity, {
    required String courseId,
    String? lectureId,
  }) => StudyTimer._(this, activity, courseId, lectureId);

  /// Adds [minutes] to the matching task. Returns whether a task got them.
  Future<bool> _record(
    StudyActivity activity,
    String courseId,
    String? lectureId,
    int minutes,
  ) async {
    if (minutes <= 0) return false;
    final task = await _taskFor(activity, courseId, lectureId);
    if (task == null) return false;
    final cap = max(1, task.estimatedMinutes) * actualMinutesCap;
    final total = min(cap, (task.actualMinutes ?? 0) + minutes);
    if (total == task.actualMinutes) return true;
    await (_db.update(
      _db.studyTasks,
    )..where((t) => t.id.equals(task.id))).write(
      StudyTasksCompanion(
        actualMinutes: Value(total),
        updatedAt: Value(_clock().toUtc()),
        dirty: const Value(true),
      ),
    );
    return true;
  }

  Future<StudyTaskRow?> _taskFor(
    StudyActivity activity,
    String courseId,
    String? lectureId,
  ) async {
    final types = switch (activity) {
      StudyActivity.notes => const ['learn_lecture'],
      StudyActivity.flashcards => const ['review_cards'],
      StudyActivity.quiz when lectureId != null => const ['quiz'],
      StudyActivity.quiz => const ['mock_exam', 'quiz'],
    };
    // A lecture-less activity matches only lecture-less tasks (whole-course quiz, cards).
    final byLecture = activity == StudyActivity.flashcards ? null : lectureId;
    if (activity == StudyActivity.notes && lectureId == null) return null;
    final query =
        _db.select(_db.studyTasks).join([
          innerJoin(
            _db.studyPlans,
            _db.studyPlans.id.equalsExp(_db.studyTasks.planId),
            useColumns: false,
          ),
        ])..where(
          _db.studyPlans.courseId.equals(courseId) &
              _db.studyPlans.deletedAt.isNull() &
              _db.studyTasks.deletedAt.isNull() &
              _db.studyTasks.type.isIn(types) &
              (byLecture == null
                  ? _db.studyTasks.lectureId.isNull()
                  : _db.studyTasks.lectureId.equals(byLecture)),
        );
    final tasks = [
      for (final r in await query.get()) r.readTable(_db.studyTasks),
    ];
    int typeRank(StudyTaskRow t) => types.indexOf(t.type);
    final open = tasks.where((t) => t.doneAt == null).toList()
      ..sort((a, b) {
        final c = typeRank(a).compareTo(typeRank(b));
        if (c != 0) return c;
        final d = a.date.compareTo(b.date);
        return d != 0 ? d : a.id.compareTo(b.id);
      });
    if (open.isNotEmpty) return open.first;
    final now = _clock();
    final today = DateTime(now.year, now.month, now.day);
    final doneToday =
        tasks
            .where(
              (t) => t.doneAt != null && !t.doneAt!.toLocal().isBefore(today),
            )
            .toList()
          ..sort((a, b) => b.doneAt!.compareTo(a.doneAt!));
    return doneToday.firstOrNull;
  }
}

/// Active time on one open study screen; from [TaskTimeTracker.start].
class StudyTimer {
  StudyTimer._(this._tracker, this.activity, this.courseId, this.lectureId)
    : _lastInput = _tracker._clock();

  final TaskTimeTracker _tracker;
  final StudyActivity activity;
  final String courseId;
  final String? lectureId;

  DateTime? _lastInput;

  /// Active time not written yet.
  var _pending = Duration.zero;

  /// Writes one after another.
  Future<void> _writing = Future.value();
  var _stopped = false;

  /// Active time counted so far (written or not), for tests and a progress display.
  Duration get counted => _counted;
  var _counted = Duration.zero;

  /// The student did something on the screen. After [stop], starts timing again (the
  /// screen came back from the background).
  void touch() {
    final now = _tracker._clock();
    if (_stopped) {
      _stopped = false;
      _lastInput = now;
      return;
    }
    _count(now);
    _lastInput = now;
    if (_pending >= const Duration(minutes: 1)) {
      final minutes = _pending.inMinutes;
      _pending -= Duration(minutes: minutes);
      _write(minutes);
    }
  }

  /// The screen closed or went to the background: counts the time since the last input and
  /// writes what is left, rounded to the nearest minute. [touch] starts it again.
  Future<void> stop() {
    if (!_stopped) {
      _count(_tracker._clock());
      _stopped = true;
      _lastInput = null;
      final minutes = (_pending.inSeconds / 60).round();
      _pending = Duration.zero;
      _write(minutes);
    }
    return _writing;
  }

  void _count(DateTime now) {
    final last = _lastInput;
    if (last == null) return;
    final gap = now.difference(last);
    if (gap <= Duration.zero || gap > idleLimit) return;
    _pending += gap;
    _counted += gap;
  }

  void _write(int minutes) {
    if (minutes <= 0) return;
    _writing = _writing.then((_) async {
      try {
        await _tracker._record(activity, courseId, lectureId, minutes);
      } catch (e) {
        debugPrint('Study time: could not save $minutes min: $e');
      }
    });
  }
}

/// For screens: `ref.read(taskTimeTrackerProvider).start(StudyActivity.notes, courseId: …,
/// lectureId: …)` in `initState`, `timer.touch()` on input, `timer.stop()` in `dispose` and
/// when the app is paused.
final taskTimeTrackerProvider = Provider<TaskTimeTracker>(
  (ref) => TaskTimeTracker(ref.watch(appDatabaseProvider)),
);
