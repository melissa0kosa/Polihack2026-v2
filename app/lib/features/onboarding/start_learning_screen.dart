import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/lecture.dart';
import '../../core/onboarding/subject_matcher.dart';
import '../courses/data/courses_providers.dart';
import '../courses/widgets/lecture_status_badge.dart';
import '../courses/widgets/state_views.dart';
import '../sources/data/sources_providers.dart';
import '../sources/data/watched_folders.dart';
import '../study_plan/data/study_plan_providers.dart';
import '../study_plan/widgets/plan_form.dart';
import 'data/onboarding_providers.dart';
import 'widgets/goal_options.dart';
import 'widgets/match_tile.dart';

enum _Step { subject, matches, goal, processing }

/// "I want to start learning …" (#79): type a subject, confirm the course
/// the app found, set the goal, and watch the lectures being processed.
class StartLearningScreen extends ConsumerStatefulWidget {
  const StartLearningScreen({super.key});

  @override
  ConsumerState<StartLearningScreen> createState() =>
      _StartLearningScreenState();
}

class _StartLearningScreenState extends ConsumerState<StartLearningScreen> {
  final _subject = TextEditingController();
  _Step _step = _Step.subject;
  bool _busy = false;
  String? _error;
  List<CourseMatch> _matches = const [];
  int _selected = 0;
  String? _courseId;
  String? _courseName;

  @override
  void dispose() {
    _subject.dispose();
    super.dispose();
  }

  Future<void> _search([String? text]) async {
    if (text != null) _subject.text = text;
    final subject = _subject.text.trim();
    if (subject.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final matches = await ref.read(courseSetupProvider).find(subject);
      if (!mounted) return;
      setState(() {
        _matches = matches;
        _selected = 0;
        _step = _Step.matches;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not search. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start(Future<String> Function() start, String name) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await start();
      if (!mounted) return;
      setState(() {
        _courseId = id;
        _courseName = name;
        _step = _Step.goal;
      });
    } on FolderException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not set up the course.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _startMatch() {
    final match = _matches[_selected].candidate;
    _start(() => ref.read(courseSetupProvider).start(match), match.name);
  }

  Future<void> _pickFolder() async {
    final String? path;
    try {
      path = await ref.read(folderPickerProvider).pickFolder();
    } catch (_) {
      setState(() => _error = 'The folder could not be opened.');
      return;
    }
    if (path == null) return;
    await _start(
      () => ref.read(courseSetupProvider).startFolder(path!),
      WatchedFolder(id: '', path: path).name,
    );
  }

  void _openPlan() {
    ref.read(selectedPlanCourseProvider.notifier).select(_courseId!);
    context.go('/plan');
  }

  @override
  Widget build(BuildContext context) {
    final Widget content = switch (_step) {
      _Step.subject => _subjectStep(),
      _Step.matches => _matchesStep(),
      _Step.goal => _goalStep(),
      _Step.processing => _processingStep(),
    };
    final error = _error;
    return Scaffold(
      appBar: AppBar(title: const Text('Start learning')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          MaxWidth(
            width: 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _StepHeader(step: _step),
                const SizedBox(height: 24),
                content,
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _subjectStep() {
    final theme = Theme.of(context);
    final courses = ref.watch(coursesProvider).value ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'What do you want to learn?',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _subject,
          autofocus: true,
          enabled: !_busy,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _search(),
          decoration: const InputDecoration(
            hintText: 'e.g. Linear Algebra',
            prefixIcon: Icon(Icons.search),
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ListenableBuilder(
            listenable: _subject,
            builder: (context, _) => FilledButton.icon(
              onPressed: _busy || _subject.text.trim().isEmpty ? null : _search,
              icon: _busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.travel_explore),
              label: const Text('Find it'),
            ),
          ),
        ),
        if (courses.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text('Or one of your courses', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in courses)
                ActionChip(
                  label: Text(c.name),
                  onPressed: _busy ? null : () => _search(c.name),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _matchesStep() {
    final theme = Theme.of(context);
    final subject = _subject.text.trim();
    if (_matches.isEmpty) {
      final moodle = ref.watch(moodleConnectionProvider).value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'We couldn’t find “$subject”',
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          Text(
            moodle == null
                ? 'Connect your university Moodle so we can look there, or '
                      'choose the folder where its files are.'
                : 'Choose the folder where its files are, or try another '
                      'name.',
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              if (moodle == null)
                FilledButton.icon(
                  onPressed: () => context.go('/sources'),
                  icon: const Icon(Icons.school_outlined),
                  label: const Text('Connect Moodle'),
                ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _pickFolder,
                icon: const Icon(Icons.folder_open),
                label: const Text('Choose a folder'),
              ),
              TextButton(
                onPressed: _busy ? null : _back,
                child: const Text('Search again'),
              ),
            ],
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _matches.length == 1 ? 'Is this it?' : 'Which one is it?',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 16),
        for (var i = 0; i < _matches.length; i++)
          MatchTile(
            match: _matches[i].candidate,
            selected: i == _selected,
            onTap: _busy ? () {} : () => setState(() => _selected = i),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _startMatch,
              icon: _busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow),
              label: const Text('Start with this'),
            ),
            TextButton(
              onPressed: _busy ? null : _pickFolder,
              child: const Text('None of these: choose a folder'),
            ),
            TextButton(
              onPressed: _busy ? null : _back,
              child: const Text('Search again'),
            ),
          ],
        ),
      ],
    );
  }

  void _back() => setState(() {
    _step = _Step.subject;
    _error = null;
  });

  Widget _goalStep() {
    final theme = Theme.of(context);
    final courseId = _courseId!;
    final existing = ref.watch(studyPlanProvider(courseId));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Why are you studying ${_courseName ?? 'it'}?',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 16),
        const GoalOptions(),
        const SizedBox(height: 24),
        if (existing.hasValue)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: PlanForm(
                key: ValueKey(existing.value?.id),
                courseId: courseId,
                initial: existing.value,
                onSaved: () {
                  ref.invalidate(studyPlanProvider(courseId));
                  setState(() => _step = _Step.processing);
                },
              ),
            ),
          )
        else
          const LinearProgressIndicator(),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () => setState(() => _step = _Step.processing),
            child: const Text('Skip for now'),
          ),
        ),
      ],
    );
  }

  Widget _processingStep() {
    final theme = Theme.of(context);
    final courseId = _courseId!;
    final lectures = ref.watch(lecturesProvider(courseId)).value ?? const [];
    final ready = lectures.where((l) => l.status == LectureStatus.ready);
    final failed = lectures.where((l) => l.status == LectureStatus.failed);
    final done = ready.length + failed.length;
    final total = lectures.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          total == 0
              ? 'Looking for lectures…'
              : done == total
              ? total == 1
                    ? 'The lecture is processed'
                    : 'All $total lectures processed'
              : 'Processing $total lectures… ${ready.length} ready',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          total == 0
              ? 'New lecture files in ${_courseName ?? 'this course'} '
                    'appear here as soon as they are found.'
              : 'Notes, flashcards and quizzes are made for every lecture. '
                    'You can start with the first ready one.',
        ),
        const SizedBox(height: 16),
        LinearProgressIndicator(value: total == 0 ? null : done / total),
        const SizedBox(height: 16),
        for (final lecture in lectures)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(lecture.title),
              subtitle: LectureStatusBadge(lecture: lecture),
              trailing: lecture.status == LectureStatus.ready
                  ? const Icon(Icons.arrow_forward)
                  : null,
              onTap: lecture.status == LectureStatus.ready
                  ? () => context.go(
                      '/courses/${Uri.encodeComponent(courseId)}'
                      '/lectures/${Uri.encodeComponent(lecture.id)}',
                    )
                  : null,
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _openPlan,
              icon: const Icon(Icons.today),
              label: const Text('Open my plan'),
            ),
            OutlinedButton(
              onPressed: () =>
                  context.go('/courses/${Uri.encodeComponent(courseId)}'),
              child: const Text('Open the course'),
            ),
          ],
        ),
      ],
    );
  }
}

class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.step});

  final _Step step;

  static const _labels = ['Subject', 'Find it', 'Goal', 'Process'];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (var i = 0; i < _labels.length; i++)
          Chip(
            visualDensity: VisualDensity.compact,
            avatar: i < step.index
                ? const Icon(Icons.check, size: 16)
                : CircleAvatar(
                    backgroundColor: i == step.index
                        ? scheme.primary
                        : scheme.surfaceContainerHighest,
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(
                        fontSize: 11,
                        color: i == step.index ? scheme.onPrimary : null,
                      ),
                    ),
                  ),
            label: Text(_labels[i]),
            backgroundColor: i == step.index ? scheme.primaryContainer : null,
          ),
      ],
    );
  }
}
