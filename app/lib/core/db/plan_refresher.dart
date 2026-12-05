import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../planner/planner.dart';
import 'database.dart';
import 'plan_advisor.dart';
import 'study_plan_repository.dart';
import 'study_preferences_repository.dart';

/// Keeps study plans up to date without the student pressing anything (#119, #79 step 6).
///
/// - At start, every plan is regenerated, so tasks missed while the app was closed move forward.
/// - When a course's live lectures change (a new lecture syncs in, one is deleted or reordered,
///   or processing sets its real estimated minutes), that course's plan is regenerated. Changes
///   are collected for [debounce], so a bulk import of many lectures causes one regeneration.
/// - When the local date changes (checked every [dayCheckInterval]), every plan is regenerated.
/// - When the study preferences change (here or synced from another device: break dates, rest
///   days, block length …), every plan is regenerated after [debounce] (#264).
///
/// Courses without a plan are left alone ([StudyPlanRepository.regenerate] does nothing there).
/// Regenerations run one after another, never in parallel.
class PlanRefresher {
  PlanRefresher(
    this._db,
    this._plans, {
    this.debounce = const Duration(seconds: 5),
    this.dayCheckInterval = const Duration(minutes: 1),
    DateTime Function()? clock,
    this.afterRefreshAll,
    Stream<StudyPreferences>? preferences,
  }) : _clock = clock ?? DateTime.now,
       _preferences = preferences; // ignore: prefer_initializing_formals

  final Stream<StudyPreferences>? _preferences;
  StreamSubscription<StudyPreferences>? _prefsSub;
  StudyPreferences? _lastPrefs;

  /// Runs after every plan was regenerated (at start and when the day changes), e.g. AI
  /// advice (#174).
  final Future<void> Function()? afterRefreshAll;

  final AppDatabase _db;
  final StudyPlanRepository _plans;
  final Duration debounce;
  final Duration dayCheckInterval;
  final DateTime Function() _clock;

  /// Course id -> what the planner reads from its lectures, as last seen.
  Map<String, String>? _seen;
  final _changedCourses = <String>{};
  bool _refreshAll = false;

  StreamSubscription<Map<String, String>>? _lectureSub;
  Timer? _debounceTimer;
  Timer? _dayTimer;
  late CalendarDate _day;
  Future<void> _running = Future.value();
  bool _started = false;
  bool _disposed = false;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    _day = CalendarDate.of(_clock());
    _refreshAll = true;
    _schedule(Duration.zero);
    _lectureSub = _watchLectures().listen(
      _lecturesChanged,
      onError: (Object e) => debugPrint('Plan refresher: $e'),
    );
    _dayTimer = Timer.periodic(dayCheckInterval, (_) => _checkDay());
    _prefsSub = _preferences?.listen((prefs) {
      final last = _lastPrefs;
      _lastPrefs = prefs;
      // The first value: start already refreshes.
      if (last == null || last == prefs) return;
      _refreshAll = true;
      _schedule(debounce);
    }, onError: (Object e) => debugPrint('Plan refresher: $e'));
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _debounceTimer?.cancel();
    _dayTimer?.cancel();
    await _lectureSub?.cancel();
    await _prefsSub?.cancel();
    await _running;
  }

  /// Resolves when the regenerations started so far are finished (for tests).
  Future<void> get idle => _running;

  Stream<Map<String, String>> _watchLectures() {
    final query = _db.select(_db.lectures)..where((l) => l.deletedAt.isNull());
    return query.watch().map((rows) {
      final parts = <String, List<String>>{};
      for (final l in rows) {
        parts
            .putIfAbsent(l.courseId, () => [])
            .add('${l.id}:${l.orderIndex}:${l.estimatedMinutes}');
      }
      return {
        for (final MapEntry(:key, :value) in parts.entries)
          key: (value..sort()).join(','),
      };
    });
  }

  void _lecturesChanged(Map<String, String> courses) {
    final seen = _seen;
    _seen = courses;
    if (seen == null) return; // the start already regenerates everything
    for (final course in {...seen.keys, ...courses.keys}) {
      if (seen[course] != courses[course]) _changedCourses.add(course);
    }
    if (_changedCourses.isNotEmpty) _schedule(debounce);
  }

  void _checkDay() {
    final today = CalendarDate.of(_clock());
    if (today == _day) return;
    _day = today;
    _refreshAll = true;
    _schedule(Duration.zero);
  }

  void _schedule(Duration delay) {
    if (_disposed) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(delay, () {
      _running = _running.then((_) => _refresh());
    });
  }

  Future<void> _refresh() async {
    if (_disposed) return;
    final all = _refreshAll;
    final courses = Set.of(_changedCourses);
    _refreshAll = false;
    _changedCourses.clear();
    try {
      if (all) {
        await _plans.regenerateAll();
        await afterRefreshAll?.call();
      } else {
        for (final course in courses) {
          if (_disposed) return;
          await _plans.regenerate(course);
        }
      }
    } catch (e) {
      debugPrint('Plan refresher: regeneration failed: $e');
    }
  }
}

/// The plan refresher, started when first read. Read it at app start.
final planRefresherProvider = Provider<PlanRefresher>((ref) {
  final refresher = PlanRefresher(
    ref.watch(appDatabaseProvider),
    ref.watch(studyPlanRepositoryProvider),
    afterRefreshAll: ref.watch(planAdvisorProvider).adviseAll,
    preferences: ref.watch(studyPreferencesRepositoryProvider).watch(),
  )..start();
  ref.onDispose(refresher.dispose);
  return refresher;
});
