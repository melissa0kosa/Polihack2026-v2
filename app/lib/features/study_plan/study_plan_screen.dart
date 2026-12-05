import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db/study_plan_repository.dart';
import '../../core/models/course.dart';
import '../../core/models/lecture.dart';
import '../../core/planner/planner.dart';
import '../courses/data/courses_providers.dart';
import '../courses/widgets/state_views.dart';
import 'data/plan_format.dart';
import 'data/study_plan_providers.dart';
import 'widgets/plan_calendar.dart';
import 'widgets/goal_picker.dart';
import 'widgets/plan_form.dart';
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
          message:
              'Add a course folder or connect Moodle, then plan your exam '
              'here.',
          actionLabel: 'Go to Sources',
          onAction: () => context.go('/sources'),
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
    final course = courses.firstWhere(
      (c) => c.id == wanted,
      orElse: () => courses.first,
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        MaxWidth(
          width: 860,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (courses.length > 1) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in courses)
                      ChoiceChip(
                        label: Text(c.name),
                        selected: c.id == course.id,
                        onSelected: (_) => ref
                            .read(selectedPlanCourseProvider.notifier)
                            .select(c.id),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              _CoursePlan(key: ValueKey(course.id), course: course),
            ],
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
        'Pick your goal and how much time you have. The plan spreads '
        'learning, review and practice over your days, and adjusts as you '
        'go.',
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
                ? 'This exam date has passed. Edit the plan to set the next '
                      'exam.'
                : 'The date you set has passed. Edit the plan to set a new '
                      'one, or remove it.',
          )
        else if (!plan.fits)
          _Banner(
            icon: Icons.warning_amber,
            text: switch (plan.goal) {
              PlanGoal.exam =>
                'This does not fit in the time you have: you would need '
                    'about ${formatHours(plan.requiredHoursPerDay)} a day. '
                    'Add study time, or focus on the weakest lectures first.',
              PlanGoal.keepUp =>
                "This week's new lectures do not fit in your study time: "
                    'you would need about '
                    '${formatHours(plan.requiredHoursPerDay)} a day. Add '
                    'study time.',
              _ when deadline != null =>
                'This does not fit by '
                    '${formatDate(deadline, thisYear: today.year)}: you '
                    'would need about ${formatHours(plan.requiredHoursPerDay)} '
                    'a day. Add study time, or pick a later date.',
              _ =>
                'This does not fit in your study time: you would need about '
                    '${formatHours(plan.requiredHoursPerDay)} a day. Add '
                    'study time.',
            },
          ),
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
        const SizedBox(height: 16),
        Text('Calendar', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        PlanCalendar(
          plan: plan,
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
