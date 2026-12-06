import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db/study_plan_repository.dart';
import '../../core/models/course.dart';
import '../../core/models/lecture.dart';
import '../../core/planner/planner.dart';
import '../courses/data/courses_providers.dart';
import '../courses/widgets/state_views.dart';
import '../shell/page_width.dart';
import 'data/plan_changes.dart';
import 'data/plan_format.dart';
import 'data/study_plan_providers.dart';
import 'widgets/month_calendar.dart';
import 'widgets/goal_picker.dart';
import 'widgets/plan_form.dart';
import 'widgets/plan_notes.dart';
import 'widgets/task_tile.dart';

/// Study plan per course: exam date and hours in, a day-by-day plan out
/// (#17), shown as today's tasks and a calendar.
class StudyPlanScreen extends ConsumerWidget {
  const StudyPlanScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final courses = ref.watch(coursesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Study plan')),
      body: switch (courses) {
        AsyncData(value: final list) when list.isEmpty => MessageView(
          icon: Icons.school_outlined,
          title: 'No courses yet',
          message: 'Add a course first, then plan your exam here.',
          actionLabel: 'Add a course',
          onAction: () => context.go('/courses/start'),
        ),
        AsyncData(value: final list) => _CoursePicker(courses: list),
        AsyncError() => ErrorView(
          what: 'your courses',
          onRetry: () => ref.invalidate(coursesProvider),
        ),
        _ => const LoadingView(),
      },
    );
  }
}

class _CoursePicker extends ConsumerWidget {
  const _CoursePicker({required this.courses});

  final List<Course> courses;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wanted = ref.watch(selectedPlanCourseProvider);
    // One course: no choice to make. Otherwise null (or a deleted course)
    // shows all courses.
    final course = courses.length == 1
        ? courses.single
        : courses.where((c) => c.id == wanted).firstOrNull;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: [
        // Grows with the window, so the calendar gets the room (#366).
        PageFrame(
          kind: PageKind.wide,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (courses.length > 1) ...[
                DropdownMenu<String?>(
                  key: const ValueKey('plan-course'),
                  // Full width.
                  expandedInsets: EdgeInsets.zero,
                  label: const Text('Course'),
                  leadingIcon: const Icon(Icons.school_outlined),
                  initialSelection: course?.id,
                  requestFocusOnTap: false,
                  onSelected: (id) =>
                      ref.read(selectedPlanCourseProvider.notifier).select(id),
                  dropdownMenuEntries: [
                    const DropdownMenuEntry(
                      value: null,
                      label: 'All courses',
                      leadingIcon: Icon(Icons.apps),
                    ),
                    for (final c in courses)
                      DropdownMenuEntry(value: c.id, label: c.name),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              if (course == null)
                _AllPlans(courses: courses)
              else
                _CoursePlan(key: ValueKey(course.id), course: course),
            ],
          ),
        ),
      ],
    );
  }
}

/// Every course together (#245): one calendar, the tasks of the picked day
/// and of today, and each course's exam or deadline.
class _AllPlans extends ConsumerStatefulWidget {
  const _AllPlans({required this.courses});

  final List<Course> courses;

  @override
  ConsumerState<_AllPlans> createState() => _AllPlansState();
}

class _AllPlansState extends ConsumerState<_AllPlans> {
  CalendarDate? _selected;

  Future<void> _setDone(String courseId, StudyTaskView task, bool done) async {
    try {
      await ref
          .read(studyPlanRepositoryProvider)
          .setTaskDone(task.id, done: done);
      if (mounted) ref.invalidate(studyPlanProvider(courseId));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Could not update the task.')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = planToday(ref);
    final names = {for (final c in widget.courses) c.id: c.name};
    final plans = <StudyPlanView>[];
    final withoutPlan = <Course>[];
    var loading = false;
    for (final c in widget.courses) {
      switch (ref.watch(studyPlanProvider(c.id))) {
        case AsyncValue(value: final p?):
          plans.add(p);
        case AsyncValue(hasValue: true):
          withoutPlan.add(c);
        case AsyncError():
          withoutPlan.add(c);
        default:
          loading = true;
      }
    }
    if (loading && plans.isEmpty) {
      return const SizedBox(height: 320, child: LoadingView());
    }
    final titles = <String, String>{
      for (final p in plans)
        for (final l
            in ref.watch(lecturesProvider(p.courseId)).value ??
                const <Lecture>[])
          l.id: l.title,
    };
    final selected = _selected;

    Widget tasksOn(CalendarDate date, String empty) {
      final rows = [
        for (final p in plans)
          for (final t in p.tasksOn(date)) (p.courseId, t),
      ];
      if (rows.isEmpty) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            empty,
            style: TextStyle(color: theme.colorScheme.outline),
          ),
        );
      }
      return Column(
        children: [
          for (final (courseId, task) in rows)
            TaskTile(
              key: ValueKey(task.id),
              task: task,
              courseId: courseId,
              courseName: names[courseId],
              lectureTitles: titles,
              onDone: (done) => _setDone(courseId, task, done),
            ),
        ],
      );
    }

    void open(String courseId) =>
        ref.read(selectedPlanCourseProvider.notifier).select(courseId);

    // Soonest exam or deadline first; open-ended plans after.
    final dated = [...plans]
      ..sort((a, b) {
        final da = planDeadline(a);
        final db = planDeadline(b);
        return switch ((da, db)) {
          (final x?, final y?) => x.compareTo(y),
          (null, null) => 0,
          (null, _) => 1,
          (_, null) => -1,
        };
      });

    final todayMinutes = [for (final p in plans) ...p.tasksOn(today)]
        .where((t) => !t.isDone)
        .fold<int>(0, (s, t) => s + t.estimatedMinutes);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Calendar', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        if (plans.isEmpty)
          Text(
            'No plans yet. Pick a course above to plan it.',
            style: TextStyle(color: theme.colorScheme.outline),
          )
        else
          CalendarWithMonth(
            plans: plans,
            courseNames: names,
            today: today,
            selected: selected,
            onSelect: (d) => setState(
              () => _selected = d == selected || d == today ? null : d,
            ),
          ),
        if (selected != null) ...[
          const SizedBox(height: 16),
          Text(
            formatDate(selected, thisYear: today.year),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          tasksOn(
            selected,
            plans.any((p) => p.examDateOrNull == selected)
                ? 'Exam day. Good luck!'
                : 'No tasks.',
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: Text('Today', style: theme.textTheme.titleLarge)),
            if (todayMinutes > 0)
              Text(
                '${formatMinutes(todayMinutes)} left',
                style: theme.textTheme.labelLarge,
              ),
          ],
        ),
        const SizedBox(height: 8),
        tasksOn(today, 'Nothing planned today. Enjoy the break.'),
        const SizedBox(height: 16),
        Text('Exams & deadlines', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        for (final p in dated)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(
                GoalPicker.icon(p.goal),
                color: theme.colorScheme.primary,
              ),
              title: Text(names[p.courseId] ?? 'Course'),
              subtitle: Text(planHeadline(p, today)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => open(p.courseId),
            ),
          ),
        for (final c in withoutPlan)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: const Icon(Icons.event_note_outlined),
              title: Text(c.name),
              subtitle: const Text('No plan yet'),
              trailing: const Text('Plan it'),
              onTap: () => open(c.id),
            ),
          ),
      ],
    );
  }
}

class _CoursePlan extends ConsumerStatefulWidget {
  const _CoursePlan({super.key, required this.course});

  final Course course;

  @override
  ConsumerState<_CoursePlan> createState() => _CoursePlanState();
}

class _CoursePlanState extends ConsumerState<_CoursePlan> {
  bool _editing = false;
  bool _refreshed = false;
  CalendarDate? _selected;

  String get _courseId => widget.course.id;

  /// Re-reads the plan after our own writes. `watchPlan` does not emit when
  /// the plan row itself changes (reported on #17), only its tasks.
  void _reload() {
    if (mounted) ref.invalidate(studyPlanProvider(_courseId));
  }

  /// Plans are generated from progress; one made on an earlier day is
  /// regenerated once, so missed days reflow.
  void _refreshIfStale(StudyPlanView plan, CalendarDate today) {
    if (_refreshed) return;
    _refreshed = true;
    final generatedOn = CalendarDate.of(plan.generatedAt.toLocal());
    final exam = plan.examDateOrNull;
    final examPassed =
        plan.goal == PlanGoal.exam &&
        (exam == null || exam.compareTo(today) <= 0);
    if (generatedOn.compareTo(today) < 0 && !examPassed) {
      ref
          .read(studyPlanRepositoryProvider)
          .regenerate(_courseId)
          .then((_) => _reload(), onError: (_) {});
    }
  }

  /// "Plan it anyway" for a lecture the plan left out (§2.11 pins).
  Future<void> _setPinned(String lectureId, String title, bool pin) async {
    final repo = ref.read(studyPlanRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      pin
          ? await repo.pinLecture(_courseId, lectureId)
          : await repo.unpinLecture(_courseId, lectureId);
      _reload();
      if (!pin) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('$title is back in the plan.'),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => _setPinned(lectureId, title, false),
            ),
          ),
        );
    } catch (_) {
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Could not change the plan.')),
        );
    }
  }

  Future<void> _setDone(StudyTaskView task, bool done) async {
    try {
      await ref
          .read(studyPlanRepositoryProvider)
          .setTaskDone(task.id, done: done);
      _reload();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Could not update the task.')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = ref.watch(studyPlanProvider(_courseId));
    // While re-reading after a write, keep showing the previous plan.
    if (plan.hasValue) {
      final p = plan.value;
      if (p == null) return _setUp();
      if (_editing) {
        return _card(
          title: 'Edit plan',
          child: PlanForm(
            courseId: _courseId,
            initial: p,
            onCancel: () => setState(() => _editing = false),
            onSaved: () {
              setState(() => _editing = false);
              _reload();
            },
          ),
        );
      }
      return _planView(p);
    }
    return switch (plan) {
      AsyncError() => SizedBox(
        height: 320,
        child: ErrorView(
          what: 'the study plan',
          onRetry: () => ref.invalidate(studyPlanProvider(_courseId)),
        ),
      ),
      _ => const SizedBox(height: 320, child: LoadingView()),
    };
  }

  Widget _card({required String title, String? intro, required Widget child}) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleLarge),
            if (intro != null) ...[
              const SizedBox(height: 4),
              Text(intro, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }

  Widget _setUp() => _card(
    title: 'Plan ${widget.course.name}',
    intro:
        'Pick a goal and your study time. We spread the work over your days '
        'and adjust as you go.',
    child: PlanForm(courseId: _courseId, onSaved: _reload),
  );

  Widget _planView(StudyPlanView plan) {
    final theme = Theme.of(context);
    final today = planToday(ref);
    _refreshIfStale(plan, today);
    final deadline = planDeadline(plan);
    final passed = deadline != null && today.daysUntil(deadline) <= 0;
    final examPassed = passed && plan.goal == PlanGoal.exam;
    final lectureTitles = <String, String>{
      for (final l
          in ref.watch(lecturesProvider(_courseId)).value ?? const <Lecture>[])
        l.id: l.title,
    };
    final todayTasks = plan.tasksOn(today);
    final selected = _selected;

    Widget tasks(List<StudyTaskView> list, String empty) => list.isEmpty
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              empty,
              style: TextStyle(color: theme.colorScheme.outline),
            ),
          )
        : Column(
            children: [
              for (final task in list)
                TaskTile(
                  key: ValueKey(task.id),
                  task: task,
                  courseId: _courseId,
                  lectureTitles: lectureTitles,
                  onDone: (done) => _setDone(task, done),
                ),
            ],
          );

    final todayMinutes = todayTasks
        .where((t) => !t.isDone)
        .fold<int>(0, (s, t) => s + t.estimatedMinutes);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: ListTile(
            leading: Icon(
              GoalPicker.icon(plan.goal),
              color: theme.colorScheme.primary,
            ),
            title: Text(planHeadline(plan, today)),
            subtitle: Text(describeHours(plan.hoursPerDay)),
            trailing: TextButton(
              onPressed: () => setState(() => _editing = true),
              child: const Text('Edit'),
            ),
          ),
        ),
        if (passed)
          _Banner(
            icon: Icons.event_busy,
            text: examPassed
                ? 'This exam has passed. Edit the plan to set the next one.'
                : 'The date you set has passed. Edit the plan to change it.',
          )
        else if (!plan.fits)
          _Banner(
            icon: Icons.warning_amber,
            text: switch (plan.goal) {
              PlanGoal.exam =>
                'Not enough time. You’d need about '
                    '${formatHours(plan.requiredHoursPerDay)} a day. Add study '
                    'time, or focus on your weakest lectures.',
              PlanGoal.keepUp =>
                'This week’s lectures don’t fit. You’d need about '
                    '${formatHours(plan.requiredHoursPerDay)} a day.',
              _ when deadline != null =>
                'Not enough time before '
                    '${formatDate(deadline, thisYear: today.year)}. You’d need '
                    'about ${formatHours(plan.requiredHoursPerDay)} a day. Add '
                    'study time, or pick a later date.',
              _ =>
                'Not enough time. You’d need about '
                    '${formatHours(plan.requiredHoursPerDay)} a day.',
            },
          ),
        PlanNotes(
          advice: plan.adviceText,
          leftOut: [
            for (final id in {
              for (final a in plan.adjustments)
                if (a.code == 'dropped') '${a.fields['lecture_id']}',
            })
              if (!plan.pinnedLectureIds.contains(id) &&
                  lectureTitles[id] != null)
                (id: id, title: lectureTitles[id]!),
          ],
          onPlanAnyway: (l) => _setPinned(l.id, l.title, true),
          changes: whyPlanChanged(
            // Left-out lectures get their own list with a button.
            [
              for (final a in plan.adjustments)
                if (a.code != 'dropped') a,
            ],
            lectureTitles: lectureTitles,
            courseNames: {
              for (final c
                  in ref.watch(coursesProvider).value ?? const <Course>[])
                c.id: c.name,
            },
            thisYear: today.year,
          ),
        ),
        const SizedBox(height: 16),
        Text('Calendar', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        CalendarWithMonth(
          plans: [plan],
          courseNames: {_courseId: widget.course.name},
          today: today,
          selected: selected,
          onSelect: (d) => setState(
            () => _selected = d == selected || d == today ? null : d,
          ),
        ),
        if (selected != null) ...[
          const SizedBox(height: 16),
          Text(
            formatDate(selected, thisYear: today.year),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          tasks(
            plan.tasksOn(selected),
            selected == plan.examDateOrNull
                ? 'Exam day. Good luck!'
                : 'No tasks.',
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: Text('Today', style: theme.textTheme.titleLarge)),
            if (todayMinutes > 0)
              Text(
                '${formatMinutes(todayMinutes)} left',
                style: theme.textTheme.labelLarge,
              ),
          ],
        ),
        const SizedBox(height: 8),
        tasks(
          todayTasks,
          examPassed ? 'No tasks.' : 'Nothing planned today. Enjoy the break.',
        ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(icon, color: scheme.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                text,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
