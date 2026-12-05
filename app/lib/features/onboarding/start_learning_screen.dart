import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/models/lecture.dart';
import '../../core/onboarding/subject_matcher.dart';
import '../courses/data/courses_providers.dart';
import '../courses/widgets/lecture_status_badge.dart';
import '../courses/widgets/sign_in_notice.dart';
import '../courses/widgets/state_views.dart';
import '../sources/data/folder_survey.dart';
import '../sources/data/sources_providers.dart';
import '../sources/data/watched_folders.dart';
import '../study_plan/data/study_plan_providers.dart';
import '../study_plan/widgets/plan_form.dart';
import 'data/course_setup.dart';
import 'data/onboarding_providers.dart';
import 'widgets/match_description.dart';

enum _Step { find, plan, ready }

/// Waits this long after the last key press before searching.
const searchDelay = Duration(milliseconds: 300);

/// "Start learning a subject" (#79): search for the course (results appear
/// while typing), add it, optionally plan for an exam, then watch the
/// lectures get ready.
class StartLearningScreen extends ConsumerStatefulWidget {
  const StartLearningScreen({super.key});

  @override
  ConsumerState<StartLearningScreen> createState() =>
      _StartLearningScreenState();
}

class _StartLearningScreenState extends ConsumerState<StartLearningScreen> {
  final _subject = TextEditingController();
  _Step _step = _Step.find;
  Timer? _debounce;

  /// Bumped on every search so a slow, older answer cannot win.
  int _searchId = 0;
  bool _searching = false;

  /// Results for [_query]; null before the first search.
  List<CourseMatch>? _matches;
  String _query = '';

  /// The candidate being added, while it is being added.
  MatchCandidate? _adding;
  bool _pickingFolder = false;
  String? _error;

  /// Something worth knowing that is not an error, e.g. a folder that became
  /// several courses (#148).
  String? _info;
  String? _courseId;
  String? _courseName;

  /// The course's folder, for folder courses: to tell "still looking" from
  /// "no lectures in it" (#178).
  String? _coursePath;

  bool get _busy => _adding != null || _pickingFolder;

  @override
  void dispose() {
    _debounce?.cancel();
    _subject.dispose();
    super.dispose();
  }

  void _onTyped(String text) {
    _debounce?.cancel();
    if (text.trim().isEmpty) {
      _searchId++;
      setState(() {
        _matches = null;
        _query = '';
        _searching = false;
        _error = null;
        _info = null;
      });
      return;
    }
    _debounce = Timer(searchDelay, _search);
  }

  Future<void> _search() async {
    _debounce?.cancel();
    final subject = _subject.text.trim();
    if (subject.isEmpty) return;
    final id = ++_searchId;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final matches = await ref.read(courseSetupProvider).find(subject);
      if (!mounted || id != _searchId) return;
      setState(() {
        _matches = matches;
        _query = subject;
      });
    } catch (_) {
      if (mounted && id == _searchId) {
        setState(() => _error = 'Could not search. Try again.');
      }
    } finally {
      if (mounted && id == _searchId) setState(() => _searching = false);
    }
  }

  void _clear() {
    _subject.clear();
    _onTyped('');
  }

  Future<void> _start(
    Future<String> Function() start,
    String name, {
    String? path,
  }) async {
    setState(() {
      _error = null;
      _info = null;
    });
    try {
      final id = await start();
      if (!mounted) return;
      setState(() {
        _courseId = id;
        _courseName = name;
        _coursePath = path;
        _step = _Step.plan;
      });
    } on FolderException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on FolderSplitException catch (e) {
      // Stay on the search: the new courses are in the results now.
      if (!mounted) return;
      setState(() => _info = e.message);
      if (_subject.text.trim().isNotEmpty) unawaited(_search());
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not set up the course.');
    }
  }

  Future<void> _add(MatchCandidate match) async {
    setState(() => _adding = match);
    await _start(
      () => ref.read(courseSetupProvider).start(match),
      match.name,
      path: match.source == MatchSource.moodle ? null : match.path,
    );
    if (mounted) setState(() => _adding = null);
  }

  Future<void> _pickFolder() async {
    setState(() {
      _pickingFolder = true;
      _error = null;
    });
    try {
      final String? path;
      try {
        path = await ref.read(folderPickerProvider).pickFolder();
      } catch (_) {
        if (mounted) setState(() => _error = 'The folder could not be opened.');
        return;
      }
      if (path == null) return;
      await _start(
        () => ref.read(courseSetupProvider).startFolder(path!),
        WatchedFolder(id: '', path: path).name,
        path: path,
      );
    } finally {
      if (mounted) setState(() => _pickingFolder = false);
    }
  }

  /// Back to step 1 and the folder dialog, after an empty folder.
  void _chooseAnotherFolder() {
    setState(() {
      _step = _Step.find;
      _courseId = null;
      _coursePath = null;
    });
    _pickFolder();
  }

  void _openPlan() {
    ref.read(selectedPlanCourseProvider.notifier).select(_courseId!);
    context.go('/plan');
  }

  void _openCourse(String id) =>
      context.go('/courses/${Uri.encodeComponent(id)}');

  @override
  Widget build(BuildContext context) {
    final Widget content = switch (_step) {
      _Step.find => _findStep(),
      _Step.plan => _planStep(),
      _Step.ready => _readyStep(),
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Start learning')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          MaxWidth(
            width: 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Stepper(step: _step),
                const SizedBox(height: 28),
                content,
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Step 1: find ────────────────────────────────────────────────────────

  Widget _findStep() {
    final theme = Theme.of(context);
    final moodle = ref.watch(moodleConnectionProvider).value;
    final error = _error;
    final info = _info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'What do you want to learn?',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        Text(
          moodle == null
              ? 'Type a course name or code. We look in your Teams and '
                    'OneDrive folders.'
              : 'Type a course name or code. We look in Moodle and your '
                    'Teams and OneDrive folders.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        ListenableBuilder(
          listenable: _subject,
          builder: (context, _) => TextField(
            controller: _subject,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: _onTyped,
            onSubmitted: (_) => _search(),
            style: theme.textTheme.titleMedium,
            decoration: InputDecoration(
              hintText: 'e.g. Algorithms, Linear Algebra, AF',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : _subject.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close),
                      onPressed: _clear,
                    ),
            ),
          ),
        ),
        if (error != null) ...[const SizedBox(height: 12), _ErrorNote(error)],
        if (info != null) ...[const SizedBox(height: 12), _InfoNote(info)],
        const SizedBox(height: 24),
        if (_matches case final matches?) _results(matches) else _yourCourses(),
        const SizedBox(height: 28),
        _CantFindIt(
          moodleConnected: moodle != null,
          busy: _busy,
          picking: _pickingFolder,
          onPickFolder: _pickFolder,
        ),
      ],
    );
  }

  Widget _yourCourses() {
    final theme = Theme.of(context);
    final courses = ref.watch(coursesProvider).value ?? const [];
    if (courses.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('ALREADY ADDED', style: theme.textTheme.labelSmall),
        const SizedBox(height: 8),
        for (final c in courses)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _ResultCard(
              icon: Icons.school_outlined,
              title: c.name,
              subtitle: 'In your courses',
              action: OutlinedButton(
                onPressed: () => _openCourse(c.id),
                child: const Text('Open'),
              ),
            ),
          ),
      ],
    );
  }

  Widget _results(List<CourseMatch> matches) {
    final theme = Theme.of(context);
    if (matches.isEmpty) {
      return _ResultCard(
        icon: Icons.search_off,
        title: 'Nothing found for “$_query”',
        subtitle:
            'Check the spelling, try the course code, or add it another way '
            'below.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          matches.length == 1
              ? '1 MATCH FOR “${_query.toUpperCase()}”'
              : '${matches.length} MATCHES FOR “${_query.toUpperCase()}”',
          style: theme.textTheme.labelSmall,
        ),
        const SizedBox(height: 8),
        for (final (i, m) in matches.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _ResultCard(
              icon: switch (m.candidate.source) {
                MatchSource.moodle => Icons.school_outlined,
                MatchSource.folder => Icons.folder_outlined,
                MatchSource.syncedFolder => Icons.cloud_sync_outlined,
              },
              title: m.candidate.name,
              subtitle: describeMatch(m.candidate),
              detail: m.candidate.source == MatchSource.syncedFolder
                  ? m.candidate.path
                  : null,
              highlighted: i == 0,
              tag: i == 0 && matches.length > 1 ? 'Best match' : null,
              action: _adding == m.candidate
                  ? const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : FilledButton.icon(
                      onPressed: _busy ? null : () => _add(m.candidate),
                      icon: const Icon(Icons.add, size: 18),
                      label: Text(
                        m.candidate.source == MatchSource.folder
                            ? 'Use'
                            : 'Add',
                      ),
                    ),
            ),
          ),
      ],
    );
  }

  // ── Step 2: plan (optional) ─────────────────────────────────────────────

  Widget _planStep() {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final courseId = _courseId!;
    final name = _courseName ?? 'it';
    final existing = ref.watch(studyPlanProvider(courseId));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: p.accentSoft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(Icons.check_circle, color: p.accent, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '$name added to your courses',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text('What’s your goal?', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(
          'Pick a goal and how much time you have, and we spread the '
          'lectures, reviews and practice over your days. You can also do '
          'this later in Study plan.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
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
                  setState(() => _step = _Step.ready);
                },
              ),
            ),
          )
        else
          const LinearProgressIndicator(),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () => setState(() => _step = _Step.ready),
            child: const Text('Skip, plan later'),
          ),
        ),
      ],
    );
  }

  // ── Step 3: lectures getting ready ──────────────────────────────────────

  Widget _readyStep() {
    final theme = Theme.of(context);
    final courseId = _courseId!;
    final lectures = ref.watch(lecturesProvider(courseId)).value ?? const [];
    final ready = lectures.where((l) => l.status == LectureStatus.ready);
    final failed = lectures.where((l) => l.status == LectureStatus.failed);
    final done = ready.length + failed.length;
    final total = lectures.length;
    final path = _coursePath;
    final survey = total == 0 && path != null
        ? ref.watch(folderSurveyProvider(path)).value
        : null;
    final nothingHere = survey != null && survey.lectures == 0;
    final name = _courseName ?? 'this course';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          nothingHere
              ? 'No lectures found in this folder'
              : total == 0 && survey != null
              ? survey.lectures == 1
                    ? 'Found 1 lecture in $name'
                    : 'Found ${survey.lectures} lectures in $name'
              : total == 0
              ? 'Looking for lectures…'
              : done == total
              ? total == 1
                    ? 'The lecture is processed'
                    : 'All $total lectures processed'
              : 'Processing $total lectures… ${ready.length} ready',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        Text(
          nothingHere
              ? survey.nothingFoundReason
              : total == 0
              ? 'New lecture files in $name '
                    'appear here as soon as they are found.'
              : 'Notes, flashcards and quizzes are made for every lecture. '
                    'Open the first ready one, or come back later.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        SignInToProcessNotice(lectures: lectures),
        const SizedBox(height: 16),
        if (!nothingHere)
          LinearProgressIndicator(value: total == 0 ? null : done / total),
        const SizedBox(height: 16),
        for (final lecture in lectures)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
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
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            if (nothingHere) ...[
              FilledButton.icon(
                onPressed: _chooseAnotherFolder,
                icon: const Icon(Icons.folder_open),
                label: const Text('Choose another folder'),
              ),
              OutlinedButton(
                onPressed: () => _openCourse(courseId),
                child: const Text('Open the course anyway'),
              ),
            ] else ...[
              FilledButton.icon(
                onPressed: _openPlan,
                icon: const Icon(Icons.today),
                label: const Text('Open my plan'),
              ),
              OutlinedButton(
                onPressed: () => _openCourse(courseId),
                child: const Text('Open the course'),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// "1 Find your course — 2 Plan — 3 Get ready", with the current step lit.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.step});

  final _Step step;

  static const _labels = ['Find your course', 'Plan (optional)', 'Get ready'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    Widget dot(int i) {
      final done = i < step.index;
      final current = i == step.index;
      return Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: done || current ? p.accent : p.surface,
          border: Border.all(color: done || current ? p.accent : p.border),
        ),
        child: done
            ? Icon(Icons.check, size: 16, color: p.onAccent)
            : Text(
                '${i + 1}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: current ? p.onAccent : p.muted,
                  fontWeight: FontWeight.w700,
                ),
              ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < _labels.length; i++) ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              dot(i),
              const SizedBox(width: 8),
              Text(
                _labels[i],
                style: theme.textTheme.labelLarge?.copyWith(
                  color: i == step.index ? p.ink : p.muted,
                  fontWeight: i == step.index ? FontWeight.w700 : null,
                ),
              ),
            ],
          ),
          if (i < _labels.length - 1)
            Container(width: 24, height: 1.5, color: p.border),
        ],
      ],
    );
  }
}

/// A search result or course row: icon, name, details and one action.
class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.detail,
    this.action,
    this.tag,
    this.highlighted = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? detail;
  final Widget? action;
  final String? tag;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.raised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: highlighted ? p.accent : p.border,
          width: highlighted ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: p.accentSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: p.accent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    if (tag != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: p.accentSoft,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          tag!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: p.accent,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(subtitle, style: theme.textTheme.bodySmall),
                if (detail != null)
                  Text(
                    detail!,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
          if (action != null) ...[const SizedBox(width: 12), action!],
        ],
      ),
    );
  }
}

/// Always-visible ways in when search does not help.
class _CantFindIt extends StatelessWidget {
  const _CantFindIt({
    required this.moodleConnected,
    required this.busy,
    required this.picking,
    required this.onPickFolder,
  });

  final bool moodleConnected;
  final bool busy;
  final bool picking;
  final VoidCallback onPickFolder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Can’t find it?', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            moodleConnected
                ? 'Add the folder where its lecture files are.'
                : 'Add the folder where its lecture files are, or connect '
                      'Moodle so we can search there too.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: busy ? null : onPickFolder,
                icon: picking
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.folder_open),
                label: const Text('Choose a folder'),
              ),
              if (!moodleConnected)
                OutlinedButton.icon(
                  onPressed: () => context.go('/courses/sources'),
                  icon: const Icon(Icons.school_outlined),
                  label: const Text('Connect Moodle'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InfoNote extends StatelessWidget {
  const _InfoNote(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        Icon(Icons.check_circle_outline, color: color, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(message)),
      ],
    );
  }
}

class _ErrorNote extends StatelessWidget {
  const _ErrorNote(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return Row(
      children: [
        Icon(Icons.error_outline, color: error, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(message, style: TextStyle(color: error)),
        ),
      ],
    );
  }
}
