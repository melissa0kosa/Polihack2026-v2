import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../planner/planner.dart' show CalendarDate;
import '../worker_client/worker_client.dart';
import '../worker_client/worker_models.dart';
import '../worker_client/worker_providers.dart';
import 'database.dart';
import 'study_plan_repository.dart';
import 'study_preferences_repository.dart';

/// Asks the worker for study-plan advice when the student turned it on (`ai_advice`,
/// contracts §2.15 / §3.3, issue #174).
///
/// - [adviseAll] asks for each live plan **at most once per plan per day**, after the
///   planner's own regeneration, and applies the answer through
///   [StudyPlanRepository.applyAdvice]. The plan stays usable without it: any error keeps
///   the plan as it is.
/// - After `quota_exceeded` nothing is asked before `retry_at`. Offline, a timeout or a
///   missing sign-in: that plan is asked again at the next [adviseAll]. Other errors: not
///   again today.
/// - With a [directory], the days asked and the quota pause are saved there, so a restart
///   does not ask again.
/// - [start] also reacts to the preference: turned on, it asks at once; turned off, the plans
///   are regenerated without the advice.
class PlanAdvisor {
  PlanAdvisor({
    required StudyPlanRepository plans,
    required StudyPreferencesRepository preferences,
    required AppDatabase db,
    required Future<PlanAdvice> Function(Map<String, Object?> summary) ask,
    Future<Directory> Function()? directory,
    DateTime Function()? clock,
  }) : _plans = plans, // ignore: prefer_initializing_formals
       _preferences = preferences, // ignore: prefer_initializing_formals
       _db = db, // ignore: prefer_initializing_formals
       _ask = ask, // ignore: prefer_initializing_formals
       _directory = directory, // ignore: prefer_initializing_formals
       _clock = clock ?? DateTime.now;

  final StudyPlanRepository _plans;
  final StudyPreferencesRepository _preferences;
  final AppDatabase _db;
  final Future<PlanAdvice> Function(Map<String, Object?> summary) _ask;
  final Future<Directory> Function()? _directory;
  final DateTime Function() _clock;

  /// Plan id -> the day (`YYYY-MM-DD`) it was last asked about.
  final _asked = <String, String>{};
  DateTime? _retryAt;
  late final Future<void> _loaded = _load();

  /// Runs one after another.
  Future<void> _running = Future.value();
  StreamSubscription<StudyPreferences>? _prefsSub;
  bool? _wasOn;
  bool _disposed = false;

  void start() {
    _prefsSub ??= _preferences.watch().listen((prefs) {
      final on = prefs.aiAdvice;
      final was = _wasOn;
      _wasOn = on;
      if (was == null || was == on) return;
      _running = _running.then(
        (_) => on ? _adviseAll() : _plans.regenerateAll(),
      );
    }, onError: (Object e) => debugPrint('Plan advice: $e'));
  }

  Future<void> dispose() async {
    _disposed = true;
    await _prefsSub?.cancel();
    await _running;
  }

  /// Asks about every live plan not asked today. Never throws.
  Future<void> adviseAll() => _running = _running.then((_) => _adviseAll());

  Future<void> _adviseAll() async {
    try {
      if (_disposed || !(await _preferences.load()).aiAdvice) return;
      await _loaded;
      final now = _clock();
      final retryAt = _retryAt;
      if (retryAt != null && now.isBefore(retryAt)) return;
      final today = CalendarDate.of(now).toString();
      _asked.removeWhere((_, day) => day != today);
      final plans = await (_db.select(
        _db.studyPlans,
      )..where((p) => p.deletedAt.isNull())).get();
      for (final plan in plans) {
        if (_disposed) return;
        if (_asked[plan.id] == today) continue;
        final summary = await _plans.adviceSummary(plan.courseId);
        if (summary == null) continue;
        try {
          final advice = await _ask(summary);
          _asked[plan.id] = today;
          await _plans.applyAdvice(
            plan.courseId,
            weights: advice.weights,
            courseWeights: advice.courseWeights,
            text: advice.text,
          );
        } on WorkerException catch (e) {
          if (e.code == 'quota_exceeded') {
            _retryAt = e.retryAt ?? now.add(const Duration(hours: 1));
            debugPrint('Plan advice: AI quota used up until $_retryAt');
            break;
          }
          if (const {
            'network_error',
            'timeout',
            'unauthorized',
          }.contains(e.code)) {
            break; // try again at the next round
          }
          debugPrint('Plan advice for ${plan.courseId} failed: $e');
          _asked[plan.id] = today;
        }
      }
      await _save();
    } catch (e) {
      debugPrint('Plan advice: $e');
    }
  }

  Future<File?> get _file async {
    final directory = _directory;
    if (directory == null) return null;
    return File(
      '${(await directory()).path}${Platform.pathSeparator}plan_advice.json',
    );
  }

  Future<void> _load() async {
    try {
      final file = await _file;
      if (file == null || !await file.exists()) return;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return;
      if (json['asked'] case final Map asked) {
        for (final MapEntry(:key, :value) in asked.entries) {
          if (key is String && value is String) _asked[key] = value;
        }
      }
      if (json['retry_at'] case final String at) {
        _retryAt = DateTime.tryParse(at)?.toLocal();
      }
    } catch (e) {
      debugPrint('Plan advice: saved state unreadable, ignored: $e');
    }
  }

  Future<void> _save() async {
    try {
      final file = await _file;
      if (file == null) return;
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'asked': _asked,
          'retry_at': _retryAt?.toUtc().toIso8601String(),
        }),
      );
    } catch (e) {
      debugPrint('Plan advice: could not save: $e');
    }
  }
}

/// The plan advisor, started when first read; the plan refresher asks it after each daily
/// regeneration.
final planAdvisorProvider = Provider<PlanAdvisor>((ref) {
  final client = ref.watch(workerClientProvider);
  final advisor = PlanAdvisor(
    plans: ref.watch(studyPlanRepositoryProvider),
    preferences: ref.watch(studyPreferencesRepositoryProvider),
    db: ref.watch(appDatabaseProvider),
    ask: client.planAdvice,
    directory: getApplicationSupportDirectory,
  )..start();
  ref.onDispose(advisor.dispose);
  return advisor;
});
