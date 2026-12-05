import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../planner/activity.dart';
import '../planner/planner.dart';
import '../models/note.dart' show NoteContent;
import '../planner/shared_days.dart';
import '../planner/triage.dart';
import 'database.dart';
import 'study_preferences_repository.dart';
import 'repositories/drift_notes_repository.dart' show decodeJsonObject;

/// A course's study plan with its tasks, for the study-plan screen (#12).
class StudyPlanView {
  const StudyPlanView({
    required this.id,
    required this.courseId,
    this.goal = PlanGoal.exam,
    CalendarDate? examDate,
    this.targetDate,
    required this.hoursPerDay,
    required this.startDate,
    required this.fits,
    required this.requiredHoursPerDay,
    required this.generatedAt,
    required this.tasks,
    this.adjustments = const [],
    this.adviceText,
    this.pinnedLectureIds = const {},
  }) : examDateOrNull = examDate;

  final String id;
  final String courseId;

  /// What the plan is for (contracts §2.11, v4).
  final PlanGoal goal;

  /// The exam date; set exactly for [PlanGoal.exam] plans.
  final CalendarDate? examDateOrNull;

  /// "Caught up by" / "revised by" (inclusive), for catch_up and revise; often null.
  final CalendarDate? targetDate;

  /// The exam date of an `exam` plan. [StudyPlanRepository.watchPlan] only returns exam plans
  /// unless asked with `anyGoal`; for other goals this throws: check [goal] or use
  /// [examDateOrNull].
  CalendarDate get examDate =>
      examDateOrNull ??
      (throw StateError('Plan $id has goal ${goal.value}, not an exam date'));
  final WeeklyHours hoursPerDay;
  final CalendarDate startDate;

  /// False when the material does not fit: show a warning with [requiredHoursPerDay].
  final bool fits;
  final double requiredHoursPerDay;
  final DateTime generatedAt;

  /// Sorted by date, done tasks of past days included.
  final List<StudyTaskView> tasks;

  /// Why this version of the plan differs from the plain one (contracts §2.11 reason codes),
  /// for the "why the plan changed" note. Codes the screen doesn't know should be ignored.
  final List<PlanAdjustment> adjustments;

  /// The AI's 1–2 sentence suggestion (contracts §2.11 `advice_text`), shown in addition to
  /// the app's own text and marked as a suggestion; null without AI advice.
  final String? adviceText;

  /// Lectures the student chose to "Plan it anyway" (contracts §2.11 `pinned_lecture_ids`,
  /// v10): triage never drops them. See [StudyPlanRepository.pinLecture].
  final Set<String> pinnedLectureIds;

  List<StudyTaskView> tasksOn(CalendarDate date) =>
      tasks.where((t) => t.date == date).toList();
}

class StudyTaskView {
  const StudyTaskView({
    required this.id,
    required this.date,
    required this.phase,
    required this.type,
    required this.estimatedMinutes,
    this.lectureId,
    this.cardCount,
    this.doneAt,
  });

  final String id;
  final CalendarDate date;

  /// Contract strings (§2.12): `learn` / `review` / `final`.
  final String phase;

  /// Contract strings (§2.12): `learn_lecture` / `review_cards` / `quiz` / `mock_exam`.
  final String type;
  final int estimatedMinutes;
  final String? lectureId;
  final int? cardCount;
  final DateTime? doneAt;

  bool get isDone => doneAt != null;
}

/// Study plans on the local database (issue #17): saves the user's inputs, (re)generates the
/// plan from real progress with [generatePlan], and records finished tasks. All writes are
/// marked dirty, so sync pushes them.
///
/// Regenerating keeps finished tasks (they are the user's history and count as progress) and
/// replaces every unfinished one. Each course keeps the same plan id, because Supabase allows
/// only one live plan per course.
class StudyPlanRepository {
  StudyPlanRepository(
    this._db, {
    DateTime Function()? clock,
    Random? random,
    StudyPreferencesRepository? preferences,
  }) : _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure(),
       _preferences = preferences ?? StudyPreferencesRepository(_db);

  final AppDatabase _db;
  final DateTime Function() _clock;
  final Random _random;
  final StudyPreferencesRepository _preferences;

  CalendarDate get _today => CalendarDate.of(_clock());
  DateTime get _now => _clock().toUtc();

  /// The live plan of a course, or null when none was created yet.
  ///
  /// By default only `exam` plans are returned (others read as no plan), so screens that use
  /// [StudyPlanView.examDate] keep working. With [anyGoal], plans of every goal are returned.
  Stream<StudyPlanView?> watchPlan(String courseId, {bool anyGoal = false}) {
    final plans = _db.select(_db.studyPlans)
      ..where((p) => p.courseId.equals(courseId) & p.deletedAt.isNull())
      ..limit(1);
    return plans.watchSingleOrNull().asyncExpand((plan) {
      if (plan == null) return Stream.value(null);
      if (!anyGoal && _goalOf(plan) != PlanGoal.exam) return Stream.value(null);
      final tasks = _db.select(_db.studyTasks)
        ..where((t) => t.planId.equals(plan.id) & t.deletedAt.isNull())
        ..orderBy([(t) => OrderingTerm(expression: t.date)]);
      return tasks.watch().map((rows) => _view(plan, rows));
    });
  }

  /// Creates or updates the plan's goal and inputs and regenerates it (the course keeps one
  /// plan; changing the goal updates it).
  ///
  /// - `exam`: [examDate] is required and must be after today.
  /// - `catch_up` / `revise`: [targetDate] is optional and must not be before today.
  /// - `keep_up`: no dates.
  ///
  /// Dates that do not belong to the goal are ignored (not stored). Throws [ArgumentError] for a
  /// missing or past date, or invalid hours ([WeeklyHours.validate]).
  Future<StudyPlanView> savePlan({
    required String courseId,
    PlanGoal goal = PlanGoal.exam,
    CalendarDate? examDate,
    CalendarDate? targetDate,
    required WeeklyHours hoursPerDay,
  }) async {
    final today = _today;
    final exam = goal == PlanGoal.exam ? examDate : null;
    final target = (goal == PlanGoal.catchUp || goal == PlanGoal.revise)
        ? targetDate
        : null;
    if (goal == PlanGoal.exam) {
      if (exam == null) {
        throw ArgumentError.notNull('examDate');
      }
      if (exam.compareTo(today) <= 0) {
        throw ArgumentError.value(exam, 'examDate', 'must be after today');
      }
    }
    if (target != null && target.compareTo(today) < 0) {
      throw ArgumentError.value(
        target,
        'targetDate',
        'must not be in the past',
      );
    }
    final invalid = hoursPerDay.validate();
    if (invalid != null) {
      throw ArgumentError.value(hoursPerDay, 'hoursPerDay', invalid);
    }
    await _db.transaction(() async {
      final existing = await _livePlan(courseId);
      await _generateAndStore(
        courseId: courseId,
        planId: existing?.id ?? _uuid(),
        goal: goal,
        examDate: exam,
        targetDate: target,
        hoursPerDay: hoursPerDay,
        today: today,
      );
    });
    return (await watchPlan(courseId, anyGoal: true).first)!;
  }

  /// Regenerates a course's plan from today's progress (after a missed day, a finished task,
  /// new lectures, quiz results). Does nothing when the course has no plan. A plan whose exam
  /// or target date has passed is left as it is.
  Future<void> regenerate(String courseId) => _db.transaction(() async {
    final plan = await _livePlan(courseId);
    if (plan == null) return;
    final goal = _goalOf(plan);
    final exam = _dateOrNull(plan.examDate);
    final target = _dateOrNull(plan.targetDate);
    if (goal == PlanGoal.exam && exam != null && exam.compareTo(_today) <= 0) {
      return;
    }
    if (target != null && target.compareTo(_today) < 0) return;
    await _generateAndStore(
      courseId: courseId,
      planId: plan.id,
      goal: goal,
      examDate: goal == PlanGoal.exam ? exam : null,
      targetDate: target,
      hoursPerDay: WeeklyHours.fromJson(decodeJsonObject(plan.hoursPerDay)),
      today: _today,
    );
  });

  /// Applies AI advice (`POST /v1/plan/advice`, contracts §3.3) to a course's plan: [weights]
  /// by lecture id (clamped to 0.5–2.0; unknown lectures are ignored) and [text] for
  /// `advice_text`. [courseWeights] (v10) by course id share the days between overlapping
  /// plans (§2.11); only this course and courses with a live plan are kept. Kept on the plan
  /// (`ai_weight` and `ai_course_weight` reason codes) for later regenerations until the next
  /// advice, and dropped when `ai_advice` is turned off. Does nothing without a plan or with
  /// `ai_advice` off.
  Future<void> applyAdvice(
    String courseId, {
    required Map<String, double> weights,
    Map<String, double> courseWeights = const {},
    required String text,
  }) => _db.transaction(() async {
    final plan = await _livePlan(courseId);
    if (plan == null || !(await _preferences.load()).aiAdvice) return;
    final goal = _goalOf(plan);
    final planned = {
      for (final p in await (_db.select(
        _db.studyPlans,
      )..where((p) => p.deletedAt.isNull())).get())
        p.courseId,
    };
    await _generateAndStore(
      courseId: courseId,
      planId: plan.id,
      goal: goal,
      examDate: goal == PlanGoal.exam ? _dateOrNull(plan.examDate) : null,
      targetDate: _dateOrNull(plan.targetDate),
      hoursPerDay: WeeklyHours.fromJson(decodeJsonObject(plan.hoursPerDay)),
      today: _today,
      advice: (
        weights: weights,
        courseWeights: {
          for (final MapEntry(key: id, value: f) in courseWeights.entries)
            if (planned.contains(id))
              id: f.clamp(minAiWeight, maxAiWeight).toDouble(),
        },
        text: text,
      ),
    );
  });

  /// "Plan it anyway" (contracts §2.11 `pinned_lecture_ids`, v10, #179): the lecture is never
  /// dropped by triage when the work doesn't fit. Saved on the course's plan (synced) and the
  /// plan is regenerated. Does nothing without a plan, or for a lecture that is not a live
  /// lecture of the course.
  Future<void> pinLecture(String courseId, String lectureId) =>
      _setPinned(courseId, lectureId, pinned: true);

  /// Undoes [pinLecture]: triage may drop the lecture again.
  Future<void> unpinLecture(String courseId, String lectureId) =>
      _setPinned(courseId, lectureId, pinned: false);

  Future<void> _setPinned(
    String courseId,
    String lectureId, {
    required bool pinned,
  }) => _db.transaction(() async {
    final plan = await _livePlan(courseId);
    if (plan == null) return;
    final ids = pinnedIdsOf(plan.pinnedLectureIds);
    if (pinned) {
      final lecture =
          await (_db.select(_db.lectures)..where(
                (l) =>
                    l.id.equals(lectureId) &
                    l.courseId.equals(courseId) &
                    l.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (lecture == null || !ids.add(lectureId)) return;
    } else if (!ids.remove(lectureId)) {
      return;
    }
    await (_db.update(
      _db.studyPlans,
    )..where((p) => p.id.equals(plan.id))).write(
      StudyPlansCompanion(
        pinnedLectureIds: Value(jsonEncode((ids.toList()..sort()))),
        updatedAt: Value(_now),
        dirty: const Value(true),
      ),
    );
    await regenerate(courseId);
  });

  /// The uuids of a `pinned_lecture_ids` JSON array; anything else is skipped.
  static Set<String> pinnedIdsOf(String json) {
    try {
      final list = jsonDecode(json);
      if (list is! List) return {};
      return {
        for (final id in list)
          if (id is String && id.isNotEmpty) id,
      };
    } on FormatException {
      return {};
    }
  }

  /// Regenerates every live plan, e.g. once a day at app start.
  Future<void> regenerateAll() async {
    final plans = await (_db.select(
      _db.studyPlans,
    )..where((p) => p.deletedAt.isNull())).get();
    for (final plan in plans) {
      await regenerate(plan.courseId);
    }
  }

  /// Ticks a task off (or un-ticks it) and refreshes the plan.
  Future<void> setTaskDone(String taskId, {required bool done}) async {
    final task = await (_db.select(
      _db.studyTasks,
    )..where((t) => t.id.equals(taskId))).getSingleOrNull();
    // A task replaced since the screen loaded it: nothing to tick (#138).
    if (task == null || task.deletedAt != null) return;
    await (_db.update(_db.studyTasks)..where((t) => t.id.equals(taskId))).write(
      StudyTasksCompanion(
        doneAt: Value(done ? _now : null),
        updatedAt: Value(_now),
        dirty: const Value(true),
      ),
    );
    final plan = await (_db.select(
      _db.studyPlans,
    )..where((p) => p.id.equals(task.planId))).getSingleOrNull();
    if (plan != null) await regenerate(plan.courseId);
  }

  // ---------------------------------------------------------------------------

  static PlanGoal _goalOf(StudyPlanRow plan) =>
      PlanGoal.parse(plan.goal, hasExamDate: plan.examDate != null);

  static CalendarDate? _dateOrNull(String? text) =>
      text == null ? null : CalendarDate.parse(text);

  Future<StudyPlanRow?> _livePlan(String courseId) =>
      (_db.select(_db.studyPlans)
            ..where((p) => p.courseId.equals(courseId) & p.deletedAt.isNull())
            ..limit(1))
          .getSingleOrNull();

  /// Generates and stores a plan together with the live plans it overlaps (contracts §2.11
  /// "Plans that overlap", v10): every plan is first generated alone to know its work, then
  /// [shareDays] splits the dates two or more plans share, and the plan is stored with its
  /// share. Other plans are stored again when they share a date with it now, or had an
  /// `exam_clash` with its course before (they may get their time back). The same synced data
  /// gives the same plans on every device.
  Future<void> _generateAndStore({
    required String courseId,
    required String planId,
    required PlanGoal goal,
    required CalendarDate? examDate,
    required CalendarDate? targetDate,
    required WeeklyHours hoursPerDay,
    required CalendarDate today,
    _Advice? advice,
  }) async {
    final target = _PlanArgs(
      courseId: courseId,
      planId: planId,
      goal: goal == PlanGoal.exam && examDate == null ? PlanGoal.keepUp : goal,
      examDate: examDate,
      targetDate: targetDate,
      hoursPerDay: hoursPerDay,
      advice: advice,
    );
    final rows = await (_db.select(
      _db.studyPlans,
    )..where((p) => p.deletedAt.isNull() & p.id.equals(planId).not())).get();
    final others = [
      for (final row in rows)
        if (_argsOf(row, today) case final args?) (row: row, args: args),
    ];
    if (others.isEmpty) {
      await _storeArgs(target, today);
      return;
    }

    final all = [target, for (final o in others) o.args];
    final names = {
      for (final c in await (_db.select(
        _db.courses,
      )..where((c) => c.id.isIn([for (final a in all) a.courseId]))).get())
        c.id: c.name,
    };
    final prefs = await _preferences.load();
    final weights = !prefs.aiAdvice
        ? const <String, double>{}
        : _sharedCourseWeights([
            target.advice?.courseWeights ??
                _courseWeightsOf(await _planRow(planId)),
            for (final o in others) _courseWeightsOf(o.row),
          ]);
    final shared = <SharedPlan>[];
    for (final a in all) {
      final alone = await _storeArgs(a, today, dryRun: true);
      shared.add(
        SharedPlan(
          planId: a.planId,
          courseId: a.courseId,
          courseName: names[a.courseId] ?? '',
          windowEnd: a.windowEnd(today),
          hasEndDate: a.hasEndDate,
          examDate: a.goal == PlanGoal.exam ? a.examDate : null,
          hours: alone.hours,
          neededMinutes: alone.generated.neededMinutes,
          weight: weights[a.courseId] ?? 1.0,
        ),
      );
    }
    final split = shareDays(
      today: today,
      plans: shared,
      breakDates: prefs.breakDates,
      sessionMinutes: prefs.sessionMinutes,
    );

    await _storeArgs(
      target,
      today,
      dayMinutes: split.minutes[planId] ?? const {},
      clashes: split.clashes[planId] ?? const [],
    );
    final targetDates = (split.minutes[planId] ?? const {}).keys.toSet();
    for (final o in others) {
      final mine = split.minutes[o.row.id] ?? const {};
      final sharesNow = mine.keys.any(targetDates.contains);
      final clashedBefore = _adjustments(
        o.row.adjustments,
      ).any((a) => a.code == 'exam_clash' && a.fields['course_id'] == courseId);
      if (!sharesNow && !clashedBefore) continue;
      await _storeArgs(
        o.args,
        today,
        dayMinutes: mine,
        clashes: split.clashes[o.row.id] ?? const [],
      );
    }
  }

  /// What [regenerate] would regenerate for [row]; null when its exam or target date has
  /// passed (such plans are left as they are).
  _PlanArgs? _argsOf(StudyPlanRow row, CalendarDate today) {
    final goal = _goalOf(row);
    final exam = _dateOrNull(row.examDate);
    final target = _dateOrNull(row.targetDate);
    if (goal == PlanGoal.exam && exam != null && exam.compareTo(today) <= 0) {
      return null;
    }
    if (target != null && target.compareTo(today) < 0) return null;
    return _PlanArgs(
      courseId: row.courseId,
      planId: row.id,
      goal: goal == PlanGoal.exam && exam == null ? PlanGoal.keepUp : goal,
      examDate: goal == PlanGoal.exam ? exam : null,
      targetDate: target,
      hoursPerDay: WeeklyHours.fromJson(decodeJsonObject(row.hoursPerDay)),
    );
  }

  Future<({GeneratedPlan generated, WeeklyHours hours})> _storeArgs(
    _PlanArgs a,
    CalendarDate today, {
    Map<CalendarDate, int> dayMinutes = const {},
    List<PlanAdjustment> clashes = const [],
    bool dryRun = false,
  }) => _store(
    courseId: a.courseId,
    planId: a.planId,
    goal: a.goal,
    examDate: a.examDate,
    targetDate: a.targetDate,
    hoursPerDay: a.hoursPerDay,
    today: today,
    advice: a.advice,
    dayMinutes: dayMinutes,
    clashes: clashes,
    dryRun: dryRun,
  );

  /// Generates one plan and stores it with its tasks. With [dryRun] nothing is written: the
  /// result says how much work the plan has and its hours, for sharing days (§2.11).
  Future<({GeneratedPlan generated, WeeklyHours hours})> _store({
    required String courseId,
    required String planId,
    required PlanGoal goal,
    required CalendarDate? examDate,
    required CalendarDate? targetDate,
    required WeeklyHours hoursPerDay,
    required CalendarDate today,
    _Advice? advice,
    Map<CalendarDate, int> dayMinutes = const {},
    List<PlanAdjustment> clashes = const [],
    bool dryRun = false,
  }) async {
    // An exam plan without a date is planned (and stored) as keep_up, like the planner does.
    if (goal == PlanGoal.exam && examDate == null) goal = PlanGoal.keepUp;
    final now = _now;
    final liveTasks = await (_db.select(
      _db.studyTasks,
    )..where((t) => t.planId.equals(planId) & t.deletedAt.isNull())).get();
    final done = liveTasks.where((t) => t.doneAt != null).toList();

    // Personalisation (contracts §2.15, #174).
    final prefs = await _preferences.load();
    final adapt = prefs.adaptToActivity;
    final pace = adapt ? await _pace() : null;
    final skipped = adapt
        ? await _skippedWeekdays(
            planId,
            hoursPerDay,
            prefs.restDays,
            today,
            breakDates: prefs.breakDates,
          )
        : const <int>{};
    final effective = effectiveHours(
      hoursPerDay,
      restDays: prefs.restDays,
      skippedWeekdays: skipped,
    );
    final mismatch = adapt
        // The hours the student set (without their rest days), not the ones lowered for
        // skipped weekdays.
        ? await _hoursMismatch(
            planId,
            effectiveHours(hoursPerDay, restDays: prefs.restDays),
            today,
          )
        : null;
    // AI advice (contracts §3.3): new advice, else the advice already on the plan. Off: none.
    final previous = await (_db.select(
      _db.studyPlans,
    )..where((p) => p.id.equals(planId))).getSingleOrNull();
    final aiWeights = !prefs.aiAdvice
        ? const <String, double>{}
        : advice?.weights ?? _aiWeightsOf(previous);
    final courseWeights = !prefs.aiAdvice
        ? const <String, double>{}
        : advice?.courseWeights ?? _courseWeightsOf(previous);
    final adviceText = !prefs.aiAdvice
        ? null
        : advice?.text ?? previous?.adviceText;
    final lectures = [
      for (final l in await _plannerLectures(
        courseId,
        done,
        withStrength: adapt,
      ))
        if (aiWeights[l.id] case final w?)
          PlannerLecture(
            id: l.id,
            orderIndex: l.orderIndex,
            estimatedMinutes: l.estimatedMinutes,
            minutesDone: l.minutesDone,
            quizScore: l.quizScore,
            strength: l.strength,
            reviewWeight: w.clamp(minAiWeight, maxAiWeight).toDouble(),
          )
        else
          l,
    ];
    final reviews = goal == PlanGoal.exam || goal == PlanGoal.revise;

    final input = PlannerInput(
      startDate: today,
      goal: goal,
      examDate: examDate,
      targetDate: targetDate,
      hoursPerDay: effective,
      lectures: lectures,
      dueCardCount: await _dueCardCount(courseId, today),
      minutesUsedToday: done
          .where((t) => t.date == today.toString())
          .fold(0, (sum, t) => sum + t.estimatedMinutes),
      pace: pace ?? 1.0,
      sessionMinutes: prefs.sessionMinutes,
      breakMinutes: prefs.breakMinutes,
      taskOrder: prefs.taskOrder,
      mix: prefs.mix,
      breakDates: prefs.breakDates,
      dayMinutes: dayMinutes,
    );
    // A dry run only measures the work: triage runs inside the plan's real share.
    if (dryRun) return (generated: generatePlan(input), hours: effective);
    final triaged = generateWithTriage(
      input,
      facts: await _triageFacts(courseId, lectures),
      pinned: previous == null
          ? const {}
          : pinnedIdsOf(previous.pinnedLectureIds),
    );
    final generated = triaged.plan;

    final inOrder = _byOrder(lectures);
    final adjustments = [
      for (var w = DateTime.monday; w <= DateTime.sunday; w++)
        if (prefs.isRestDay(w) && hoursPerDay.forWeekday(w) > 0)
          PlanAdjustment.restDay(w),
      ...clashes,
      for (final MapEntry(key: date, value: minutes)
          in (generated.breakDateMinutes.entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key))))
        PlanAdjustment.breakDate('$date', minutes),
      for (var w = DateTime.monday; w <= DateTime.sunday; w++)
        if (skipped.contains(w)) PlanAdjustment.skippedWeekday(w),
      if (pace != null &&
          (pace - 1).abs() > paceTolerance &&
          lectures.any((l) => l.remainingMinutes > 0))
        PlanAdjustment.pace(pace),
      ?mismatch,
      ..._behind(liveTasks, today),
      if (reviews)
        for (final l in inOrder)
          if (l.strength == LectureStrength.weak)
            PlanAdjustment.weakLecture(l.id),
      if (reviews)
        for (final l in inOrder)
          if (l.strength == LectureStrength.strong)
            PlanAdjustment.strongLecture(l.id),
      for (final l in inOrder)
        if (l.reviewWeight != 1.0)
          PlanAdjustment.aiWeight(l.id, l.reviewWeight),
      for (final id in courseWeights.keys.toList()..sort())
        PlanAdjustment.aiCourseWeight(id, courseWeights[id]!),
      ...triaged.dropped,
    ];

    await _db
        .into(_db.studyPlans)
        .insertOnConflictUpdate(
          StudyPlansCompanion.insert(
            id: planId,
            courseId: courseId,
            goal: Value(goal.value),
            examDate: Value(examDate?.toString()),
            targetDate: Value(targetDate?.toString()),
            hoursPerDay: jsonEncode(hoursPerDay.toJson()),
            startDate: today.toString(),
            fits: generated.fits,
            requiredHoursPerDay: generated.requiredHoursPerDay,
            generatedAt: now,
            adjustments: Value(
              jsonEncode([for (final a in adjustments) a.toJson()]),
            ),
            adviceText: Value(adviceText),
            updatedAt: Value(now),
            deletedAt: const Value(null),
            dirty: const Value(true),
          ),
        );

    // Finished tasks stay as progress and history. Unfinished ones are matched to the new
    // plan and keep their ids (#138): a screen still showing them can tick them, rows do not
    // jump, and only real changes are written (and synced).
    final open = liveTasks.where((t) => t.doneAt == null).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final reused = _matchTasks(open, generated.tasks);
    for (final (index, task) in generated.tasks.indexed) {
      final existing = reused[index];
      if (existing == null) {
        await _db
            .into(_db.studyTasks)
            .insert(
              StudyTasksCompanion.insert(
                id: _uuid(),
                planId: planId,
                date: task.date.toString(),
                phase: task.phase.value,
                type: task.type.value,
                lectureId: Value(task.lectureId),
                cardCount: Value(task.cardCount),
                estimatedMinutes: task.estimatedMinutes,
                updatedAt: Value(now),
                dirty: const Value(true),
              ),
            );
        continue;
      }
      final unchanged =
          existing.date == task.date.toString() &&
          existing.phase == task.phase.value &&
          existing.estimatedMinutes == task.estimatedMinutes &&
          existing.cardCount == task.cardCount;
      if (unchanged) continue;
      await (_db.update(
        _db.studyTasks,
      )..where((t) => t.id.equals(existing.id))).write(
        StudyTasksCompanion(
          date: Value(task.date.toString()),
          phase: Value(task.phase.value),
          cardCount: Value(task.cardCount),
          estimatedMinutes: Value(task.estimatedMinutes),
          updatedAt: Value(now),
          dirty: const Value(true),
        ),
      );
    }
    final kept = {for (final t in reused.values) t.id};
    for (final task in open) {
      if (kept.contains(task.id)) continue;
      await (_db.update(
        _db.studyTasks,
      )..where((t) => t.id.equals(task.id))).write(
        StudyTasksCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          dirty: const Value(true),
        ),
      );
    }
    return (generated: generated, hours: effective);
  }

  /// Strength (whether or not the plan adapts) and exam topics per lecture, for triage
  /// (contracts §2.11, v10). A lecture has no exam topics only when it has a note and none of
  /// its notes lists one.
  Future<Map<String, TriageFacts>> _triageFacts(
    String courseId,
    List<PlannerLecture> lectures,
  ) async {
    if (lectures.isEmpty) return const {};
    final scores = await _recentScores(courseId);
    final lapses = await _averageLapses(courseId);
    final ids = [for (final l in lectures) l.id];
    final notes = await (_db.select(
      _db.notes,
    )..where((n) => n.lectureId.isIn(ids) & n.deletedAt.isNull())).get();
    final topics = <String, bool>{};
    for (final n in notes) {
      bool has;
      try {
        has = NoteContent.fromJson(decodeJsonObject(n.content))
            .examTopics
            .isNotEmpty;
      } on Object {
        has =
            true; // Unreadable: keep the lecture rather than call it low yield.
      }
      topics[n.lectureId] = (topics[n.lectureId] ?? false) || has;
    }
    return {
      for (final l in lectures)
        l.id: TriageFacts(
          strength: lectureStrength(
            recentScores: scores[l.id] ?? const [],
            averageLapses: lapses[l.id],
          ),
          hasExamTopics: topics[l.id] ?? true,
        ),
    };
  }

  /// Pairs each new task (by index in [planned]) with an existing unfinished row it can reuse:
  /// first the same day, type and lecture, then the same type and lecture on another day (the
  /// task moved), earliest first. Every row is used at most once; extra rows stay unpaired.
  static Map<int, StudyTaskRow> _matchTasks(
    List<StudyTaskRow> open,
    List<PlannedTask> planned,
  ) {
    final pairs = <int, StudyTaskRow>{};
    final free = [...open];
    for (final sameDay in [true, false]) {
      for (final (index, task) in planned.indexed) {
        if (pairs.containsKey(index)) continue;
        final i = free.indexWhere(
          (row) =>
              row.type == task.type.value &&
              row.lectureId == task.lectureId &&
              (!sameDay || row.date == task.date.toString()),
        );
        if (i >= 0) pairs[index] = free.removeAt(i);
      }
    }
    return pairs;
  }

  /// Unfinished tasks from before today: work the plan moves to the next days. One code per
  /// lecture (in the order first missed), plus one without a lecture for card reviews and
  /// whole-course tasks.
  static List<PlanAdjustment> _behind(
    List<StudyTaskRow> liveTasks,
    CalendarDate today,
  ) {
    final missed =
        liveTasks
            .where(
              (t) => t.doneAt == null && t.date.compareTo(today.toString()) < 0,
            )
            .toList()
          ..sort((a, b) {
            final byDate = a.date.compareTo(b.date);
            return byDate != 0 ? byDate : a.id.compareTo(b.id);
          });
    final byLecture = <String?, int>{};
    for (final t in missed) {
      final key =
          t.type == PlanTaskType.reviewCards.value ||
              t.type == PlanTaskType.mockExam.value
          ? null
          : t.lectureId;
      byLecture[key] = (byLecture[key] ?? 0) + t.estimatedMinutes;
    }
    return [
      for (final e in byLecture.entries)
        if (e.value > 0) PlanAdjustment.behind(e.value, lectureId: e.key),
    ];
  }

  static List<PlannerLecture> _byOrder(List<PlannerLecture> lectures) =>
      [...lectures]..sort((a, b) {
        final byOrder = a.orderIndex.compareTo(b.orderIndex);
        return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
      });

  /// The student's pace from the last measured `learn_lecture` tasks of any course.
  Future<double?> _pace() async {
    final rows =
        await (_db.select(_db.studyTasks)
              ..where(
                (t) =>
                    t.deletedAt.isNull() &
                    t.doneAt.isNotNull() &
                    t.actualMinutes.isNotNull() &
                    t.type.equals(PlanTaskType.learnLecture.value),
              )
              ..orderBy([
                (t) => OrderingTerm.desc(t.doneAt),
                (t) => OrderingTerm.asc(t.id),
              ])
              ..limit(paceTaskWindow))
            .get();
    return paceFactor([
      for (final t in rows) (t.estimatedMinutes, t.actualMinutes!),
    ]);
  }

  /// The plan's weekly hours against the time measured on its tasks (`hours_mismatch`).
  Future<PlanAdjustment?> _hoursMismatch(
    String planId,
    WeeklyHours hours,
    CalendarDate today,
  ) async {
    final all = await (_db.select(
      _db.studyTasks,
    )..where((t) => t.planId.equals(planId))).get();
    if (all.isEmpty) return null;
    final since = all
        .map((t) => CalendarDate.parse(t.date))
        .reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
    return hoursMismatch(
      hours: hours,
      measured: [
        for (final t in all)
          if (t.deletedAt == null && t.actualMinutes != null)
            (CalendarDate.parse(t.date), t.actualMinutes!),
      ],
      since: since,
      today: today,
    );
  }

  /// Weekdays this plan's tasks usually don't get done on, over the last 4 weeks. A day counts
  /// as planned when it had study hours, wasn't a rest day and the plan already existed (on or
  /// after its first task's date); as done when a task of the plan was ticked off that day.
  Future<Set<int>> _skippedWeekdays(
    String planId,
    WeeklyHours hours,
    Set<int> restDays,
    CalendarDate today, {
    Set<CalendarDate> breakDates = const {},
  }) async {
    final all = await (_db.select(
      _db.studyTasks,
    )..where((t) => t.planId.equals(planId))).get();
    if (all.isEmpty) return const {};
    final first = all
        .map((t) => CalendarDate.parse(t.date))
        .reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
    final doneDays = {
      for (final t in all)
        if (t.doneAt != null && t.deletedAt == null)
          CalendarDate.of(t.doneAt!.toLocal()),
    };
    final planned = [
      for (var i = 1; i <= skippedWeekdayLookback; i++)
        if (today.addDays(-i) case final d
            when d.compareTo(first) >= 0 &&
                hours.forWeekday(d.weekday) > 0 &&
                !restDays.contains(d.weekday) &&
                !breakDates.contains(d))
          d,
    ];
    return skippedWeekdays(plannedDays: planned, doneDays: doneDays);
  }

  Future<List<PlannerLecture>> _plannerLectures(
    String courseId,
    List<StudyTaskRow> doneTasks, {
    bool withStrength = false,
  }) async {
    final lectures = await (_db.select(
      _db.lectures,
    )..where((l) => l.courseId.equals(courseId) & l.deletedAt.isNull())).get();

    final studied = <String, int>{};
    for (final t in doneTasks) {
      if (t.type == PlanTaskType.learnLecture.value && t.lectureId != null) {
        studied[t.lectureId!] =
            (studied[t.lectureId!] ?? 0) + t.estimatedMinutes;
      }
    }

    // Quiz score: average of the last 3 finished attempts on that lecture.
    final scores = await _recentScores(courseId);

    final lapses = withStrength
        ? await _averageLapses(courseId)
        : const <String, double>{};

    return [
      for (final l in lectures)
        PlannerLecture(
          id: l.id,
          orderIndex: l.orderIndex,
          estimatedMinutes: l.estimatedMinutes,
          minutesDone: studied[l.id] ?? 0,
          quizScore: switch (scores[l.id]) {
            final s? when s.isNotEmpty => s.reduce((a, b) => a + b) / s.length,
            _ => null,
          },
          strength: withStrength
              ? lectureStrength(
                  recentScores: scores[l.id] ?? const [],
                  averageLapses: lapses[l.id],
                )
              : LectureStrength.normal,
        ),
    ];
  }

  /// The last 3 finished quiz scores per lecture, most recent first.
  Future<Map<String, List<double>>> _recentScores(String courseId) async {
    final attempts =
        await (_db.select(_db.quizAttempts)
              ..where(
                (a) =>
                    a.courseId.equals(courseId) &
                    a.deletedAt.isNull() &
                    a.finishedAt.isNotNull() &
                    a.lectureId.isNotNull(),
              )
              ..orderBy([(a) => OrderingTerm.desc(a.finishedAt)]))
            .get();
    final scores = <String, List<double>>{};
    for (final a in attempts) {
      final list = scores.putIfAbsent(a.lectureId!, () => []);
      if (list.length < 3) list.add(a.score);
    }
    return scores;
  }

  /// Average flashcard lapses per lecture (live cards with a state).
  Future<Map<String, double>> _averageLapses(String courseId) async {
    final lapses = <String, double>{};
    final avg = _db.cardStates.lapses.avg();
    final rows =
        await (_db.selectOnly(_db.cardStates).join([
                innerJoin(
                  _db.flashcards,
                  _db.flashcards.id.equalsExp(_db.cardStates.cardId),
                  useColumns: false,
                ),
              ])
              ..addColumns([_db.flashcards.lectureId, avg])
              ..where(
                _db.flashcards.courseId.equals(courseId) &
                    _db.flashcards.deletedAt.isNull() &
                    _db.cardStates.deletedAt.isNull(),
              )
              ..groupBy([_db.flashcards.lectureId]))
            .get();
    for (final r in rows) {
      final id = r.read(_db.flashcards.lectureId);
      final value = r.read(avg);
      if (id != null && value != null) lapses[id] = value;
    }
    return lapses;
  }

  /// Share of planned days with something done, per weekday, over the last 4 weeks (for
  /// `weekday_done_rate`); null for a weekday with nothing planned.
  Future<Map<String, double?>> _weekdayDoneRates(
    String planId,
    WeeklyHours hours,
    Set<int> restDays,
    CalendarDate today, {
    Set<CalendarDate> breakDates = const {},
  }) async {
    final all = await (_db.select(
      _db.studyTasks,
    )..where((t) => t.planId.equals(planId))).get();
    final planned = <int, int>{}, done = <int, int>{};
    if (all.isNotEmpty) {
      final first = all
          .map((t) => CalendarDate.parse(t.date))
          .reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
      final doneDays = {
        for (final t in all)
          if (t.doneAt != null && t.deletedAt == null)
            CalendarDate.of(t.doneAt!.toLocal()),
      };
      for (var i = 1; i <= skippedWeekdayLookback; i++) {
        final d = today.addDays(-i);
        if (d.compareTo(first) < 0 ||
            hours.forWeekday(d.weekday) <= 0 ||
            restDays.contains(d.weekday) ||
            breakDates.contains(d)) {
          continue;
        }
        planned[d.weekday] = (planned[d.weekday] ?? 0) + 1;
        if (doneDays.contains(d)) done[d.weekday] = (done[d.weekday] ?? 0) + 1;
      }
    }
    return {
      for (var w = DateTime.monday; w <= DateTime.sunday; w++)
        weekdayKey(w): switch (planned[w]) {
          final n? when n > 0 => ((done[w] ?? 0) / n * 100).round() / 100,
          _ => null,
        },
    };
  }

  /// The summary of a course's plan for `POST /v1/plan/advice` (contracts §3.3): no file
  /// content, lecture titles only. Null without a live plan or lectures.
  Future<Map<String, Object?>?> adviceSummary(String courseId) async {
    final plan = await _livePlan(courseId);
    if (plan == null) return null;
    final today = _today;
    final prefs = await _preferences.load();
    final goal = _goalOf(plan);
    final tasks = await (_db.select(
      _db.studyTasks,
    )..where((t) => t.planId.equals(plan.id) & t.deletedAt.isNull())).get();
    final rows =
        await (_db.select(_db.lectures)
              ..where((l) => l.courseId.equals(courseId) & l.deletedAt.isNull())
              ..orderBy([(l) => OrderingTerm(expression: l.orderIndex)])
              ..limit(100))
            .get();
    if (rows.isEmpty) return null;
    final inputs = {
      for (final l in await _plannerLectures(
        courseId,
        tasks.where((t) => t.doneAt != null).toList(),
      ))
        l.id: l,
    };
    final lapses = await _averageLapses(courseId);
    final scores = await _recentScores(courseId);
    final plannedMinutes = <String, int>{};
    for (final t in tasks) {
      if (t.doneAt == null && t.lectureId != null) {
        plannedMinutes[t.lectureId!] =
            (plannedMinutes[t.lectureId!] ?? 0) + t.estimatedMinutes;
      }
    }
    final end = switch (goal) {
      PlanGoal.exam => _dateOrNull(plan.examDate),
      _ => _dateOrNull(plan.targetDate),
    };
    final hours = WeeklyHours.fromJson(decodeJsonObject(plan.hoursPerDay));
    return {
      'course_id': courseId,
      'goal': goal.value,
      'days_left': end == null ? null : max(0, today.daysUntil(end)),
      'output_language': rows.first.outputLanguage,
      'pace': await _pace(),
      'weekday_done_rate': await _weekdayDoneRates(
        plan.id,
        hours,
        prefs.restDays,
        today,
        breakDates: prefs.breakDates,
      ),
      'preferences': {
        'session_minutes': prefs.sessionMinutes,
        'task_order': prefs.taskOrder.value,
        'mix': prefs.mix.value,
      },
      'lectures': [
        for (final l in rows)
          {
            'lecture_id': l.id,
            'title': l.title,
            'learned': (inputs[l.id]?.remainingMinutes ?? 1) == 0,
            'quiz_score': scores[l.id]?.reduce(max),
            'avg_lapses': lapses[l.id],
            'planned_minutes': plannedMinutes[l.id] ?? 0,
          },
      ],
      'other_exams': await _otherExams(plan.id, today),
    };
  }

  /// The other live exam plans with a date after [today], nearest exam first, at most 10
  /// (contracts §3.3 `other_exams`, v10). Every live plan starts today, so they all overlap
  /// this one. `remaining_minutes`: their unfinished tasks from today on.
  Future<List<Map<String, Object?>>> _otherExams(
    String planId,
    CalendarDate today,
  ) async {
    final rows =
        await (_db.select(_db.studyPlans)..where(
              (p) =>
                  p.deletedAt.isNull() &
                  p.id.equals(planId).not() &
                  p.examDate.isNotNull() &
                  p.examDate.isBiggerThanValue(today.toString()),
            ))
            .get();
    final exams =
        [
          for (final p in rows)
            if (_goalOf(p) == PlanGoal.exam) p,
        ]..sort((a, b) {
          final byDate = a.examDate!.compareTo(b.examDate!);
          return byDate != 0 ? byDate : a.courseId.compareTo(b.courseId);
        });
    final out = <Map<String, Object?>>[];
    for (final p in exams) {
      if (out.length == 10) break;
      final course = await (_db.select(
        _db.courses,
      )..where((c) => c.id.equals(p.courseId))).getSingleOrNull();
      if (course == null || course.deletedAt != null) continue;
      final open =
          await (_db.select(_db.studyTasks)..where(
                (t) =>
                    t.planId.equals(p.id) &
                    t.deletedAt.isNull() &
                    t.doneAt.isNull() &
                    t.date.isBiggerOrEqualValue(today.toString()),
              ))
              .get();
      final scores = await _recentScores(p.courseId);
      final best = [
        for (final s in scores.values)
          if (s.isNotEmpty) s.take(3).reduce(max),
      ];
      out.add({
        'course_id': p.courseId,
        'course_title': course.name.length > 300
            ? course.name.substring(0, 300)
            : course.name,
        'exam_date': p.examDate,
        'remaining_minutes': open.fold<int>(
          0,
          (sum, t) => sum + t.estimatedMinutes,
        ),
        'avg_quiz_score': best.isEmpty
            ? null
            : best.reduce((a, b) => a + b) / best.length,
      });
    }
    return out;
  }

  /// Cards of this course due by the end of today (live cards only).
  Future<int> _dueCardCount(String courseId, CalendarDate today) async {
    final local = _clock();
    final endOfToday = DateTime(
      local.year,
      local.month,
      local.day,
    ).add(const Duration(days: 1)).toUtc();
    final count = _db.cardStates.cardId.count();
    final query =
        _db.selectOnly(_db.cardStates).join([
            innerJoin(
              _db.flashcards,
              _db.flashcards.id.equalsExp(_db.cardStates.cardId),
              useColumns: false,
            ),
          ])
          ..addColumns([count])
          ..where(
            _db.flashcards.courseId.equals(courseId) &
                _db.flashcards.deletedAt.isNull() &
                _db.cardStates.deletedAt.isNull() &
                _db.cardStates.due.isSmallerThanValue(endOfToday),
          );
    return (await query.getSingle()).read(count) ?? 0;
  }

  StudyPlanView _view(StudyPlanRow plan, List<StudyTaskRow> rows) =>
      StudyPlanView(
        id: plan.id,
        courseId: plan.courseId,
        goal: _goalOf(plan),
        examDate: _dateOrNull(plan.examDate),
        targetDate: _dateOrNull(plan.targetDate),
        hoursPerDay: WeeklyHours.fromJson(decodeJsonObject(plan.hoursPerDay)),
        startDate: CalendarDate.parse(plan.startDate),
        fits: plan.fits,
        requiredHoursPerDay: plan.requiredHoursPerDay,
        generatedAt: plan.generatedAt.toUtc(),
        adjustments: _adjustments(plan.adjustments),
        adviceText: plan.adviceText,
        pinnedLectureIds: pinnedIdsOf(plan.pinnedLectureIds),
        tasks: [
          for (final t in rows)
            StudyTaskView(
              id: t.id,
              date: CalendarDate.parse(t.date),
              phase: t.phase,
              type: t.type,
              estimatedMinutes: t.estimatedMinutes,
              lectureId: t.lectureId,
              cardCount: t.cardCount,
              doneAt: t.doneAt?.toUtc(),
            ),
        ],
      );

  /// The `ai_weight` codes stored on [plan], by lecture id.
  /// The `ai_course_weight` codes on [plan] (v10), by course id.
  static Map<String, double> _courseWeightsOf(StudyPlanRow? plan) => {
    if (plan != null)
      for (final a in _adjustments(plan.adjustments))
        if (a.code == 'ai_course_weight' &&
            a.fields['course_id'] is String &&
            a.fields['factor'] is num)
          a.fields['course_id']! as String: (a.fields['factor']! as num)
              .toDouble()
              .clamp(minAiWeight, maxAiWeight)
              .toDouble(),
  };

  /// One weight per course for sharing days (§2.11): the average of that course's
  /// `ai_course_weight` codes over every plan that has one, so all devices agree.
  static Map<String, double> _sharedCourseWeights(
    List<Map<String, double>> perPlan,
  ) {
    final sums = <String, (double, int)>{};
    for (final weights in perPlan) {
      for (final MapEntry(key: id, value: f) in weights.entries) {
        final (sum, n) = sums[id] ?? (0.0, 0);
        sums[id] = (sum + f, n + 1);
      }
    }
    return {
      for (final MapEntry(key: id, value: (sum, n)) in sums.entries)
        id: sum / n,
    };
  }

  Future<StudyPlanRow?> _planRow(String planId) => (_db.select(
    _db.studyPlans,
  )..where((p) => p.id.equals(planId))).getSingleOrNull();

  static Map<String, double> _aiWeightsOf(StudyPlanRow? plan) => {
    if (plan != null)
      for (final a in _adjustments(plan.adjustments))
        if (a.code == 'ai_weight' &&
            a.fields['lecture_id'] is String &&
            a.fields['factor'] is num)
          a.fields['lecture_id']! as String: (a.fields['factor']! as num)
              .toDouble(),
  };

  static List<PlanAdjustment> _adjustments(String json) {
    try {
      final list = jsonDecode(json);
      if (list is! List) return const [];
      return [
        for (final item in list)
          if (item is Map && item['code'] is String)
            PlanAdjustment.fromJson(item.cast<String, Object?>()),
      ];
    } on FormatException {
      return const [];
    }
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

final studyPlanRepositoryProvider = Provider<StudyPlanRepository>(
  (ref) => StudyPlanRepository(
    ref.watch(appDatabaseProvider),
    preferences: ref.watch(studyPreferencesRepositoryProvider),
  ),
);

/// One plan to (re)generate: its stored settings, or new ones from [StudyPlanRepository.savePlan].
class _PlanArgs {
  const _PlanArgs({
    required this.courseId,
    required this.planId,
    required this.goal,
    required this.examDate,
    required this.targetDate,
    required this.hoursPerDay,
    this.advice,
  });

  final String courseId;
  final String planId;
  final PlanGoal goal;
  final CalendarDate? examDate;
  final CalendarDate? targetDate;
  final WeeklyHours hoursPerDay;
  final _Advice? advice;

  bool get hasEndDate =>
      (goal == PlanGoal.exam && examDate != null) || targetDate != null;

  /// The last date the plan is active (§2.11): the day before the exam, the target date, or
  /// the end of the planner's window.
  CalendarDate windowEnd(CalendarDate today) => switch (goal) {
    PlanGoal.exam when examDate != null => examDate!.addDays(-1),
    PlanGoal.catchUp when targetDate != null => targetDate!,
    PlanGoal.revise when targetDate != null => targetDate!,
    PlanGoal.catchUp => today.addDays(openCatchUpDays - 1),
    PlanGoal.revise => today.addDays(openReviseDays - 1),
    _ => today.addDays(keepUpDays - 1),
  };
}

/// AI advice to apply to a plan (contracts §3.3): lecture weights, course weights (v10) and
/// the advice text.
typedef _Advice = ({
  Map<String, double> weights,
  Map<String, double> courseWeights,
  String text,
});
