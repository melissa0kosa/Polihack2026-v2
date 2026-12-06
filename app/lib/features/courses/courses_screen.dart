import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/course.dart';
import '../../core/models/lecture.dart';
import '../chat/chat_feature.dart';
import 'data/course_order.dart';
import 'data/course_term.dart';
import 'data/courses_providers.dart';
import 'widgets/course_color.dart';
import 'widgets/process_course_button.dart';
import 'widgets/processing_pause_banner.dart';
import 'widgets/state_views.dart';
import 'widgets/sync_sources_bar.dart';

/// List of the user's courses: search them, filter by semester, and drag
/// them into your own order.
class CoursesScreen extends ConsumerStatefulWidget {
  const CoursesScreen({super.key});

  @override
  ConsumerState<CoursesScreen> createState() => _CoursesScreenState();
}

class _CoursesScreenState extends ConsumerState<CoursesScreen> {
  final _search = TextEditingController();
  TermFilter _term = const AllTerms();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _filtering => _search.text.trim().isNotEmpty || _term is! AllTerms;

  bool _matches(Course c) {
    final q = _search.text.trim().toLowerCase();
    return _term.matches(c) &&
        (q.isEmpty ||
            c.name.toLowerCase().contains(q) ||
            (c.code?.toLowerCase().contains(q) ?? false));
  }

  /// Room kept on each side of the centred search for the title and the
  /// "Start learning a subject" button.
  static const _sideRoom = 300.0;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, c) => _build(context, c.maxWidth));

  Widget _build(BuildContext context, double width) {
    final courses = ref.watch(coursesProvider);
    final isDemo = ref.watch(coursesRepositoryProvider).isDemo;
    final list = courses.value ?? const <Course>[];
    final hasCourses = list.isNotEmpty;
    // In the middle of the header when there is room between the title and
    // the button; otherwise on a row below the header.
    final middle = width - 2 * _sideRoom;
    final wide = middle >= 320;
    final finder = hasCourses
        ? _Finder(
            controller: _search,
            filters: termFilters(list),
            term: _term,
            onChanged: () => setState(() {}),
            onTerm: (t) => setState(() => _term = t),
          )
        : null;

    return Scaffold(
      appBar: AppBar(
        // One row: title, the search in the middle, the actions. Equal
        // space on both sides keeps the search centred.
        title: Row(
          children: [
            const Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Courses'),
              ),
            ),
            if (wide && finder != null)
              SizedBox(width: min(520, middle), child: finder),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // A label, not a chip: it isn't something to click.
                      if (isDemo) ...[
                        Icon(
                          Icons.info_outline,
                          size: 16,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Demo data',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        const SizedBox(width: 16),
                      ],
                      // In the header, where the page's main action belongs
                      // on desktop (not a floating button over the list).
                      if (hasCourses)
                        MediaQuery.sizeOf(context).width < 600
                            ? IconButton.filled(
                                onPressed: () => context.go('/courses/start'),
                                tooltip: 'Start learning a subject',
                                icon: const Icon(Icons.add),
                              )
                            : FilledButton.icon(
                                onPressed: () => context.go('/courses/start'),
                                icon: const Icon(Icons.add, size: 18),
                                label: const Text('Start learning a subject'),
                              ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      // The search and sources bar never take more than part of the height:
      // on a short window or with large text they scroll, and the list keeps
      // its room (#372).
      body: LayoutBuilder(
        builder: (context, box) => Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.4),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!wide && finder != null)
                      MaxWidth(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                          child: finder,
                        ),
                      ),
                    const MaxWidth(child: SyncSourcesBar()),
                  ],
                ),
              ),
            ),
            Expanded(child: _body(context, courses)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, AsyncValue<List<Course>> courses) {
    return switch (courses) {
      AsyncData(value: final list) when list.isEmpty => MessageView(
        icon: Icons.school_outlined,
        title: 'No courses yet',
        message:
            'Search for a subject. We find it in Moodle or your folders and '
            'set it up.',
        actionLabel: 'Start learning a subject',
        onAction: () => context.go('/courses/start'),
      ),
      AsyncData(value: final all) => MaxWidth(
        child: Column(
          children: [
            const ProcessingPauseBanner(),
            Expanded(child: _list(all)),
          ],
        ),
      ),
      AsyncError() => ErrorView(
        what: 'courses',
        onRetry: () => ref.invalidate(coursesProvider),
      ),
      _ => const LoadingView(),
    };
  }

  Widget _list(List<Course> all) {
    final ordered = inOrder(all, ref.watch(courseOrderProvider));
    // Room for the last course to scroll clear of the window's edge.
    const padding = EdgeInsets.fromLTRB(16, 16, 16, 88);
    if (_filtering) {
      final shown = ordered.where(_matches).toList();
      if (shown.isEmpty) {
        return MessageView(
          icon: Icons.search_off,
          title: 'No courses match',
          message: 'Try another word or semester.',
          actionLabel: 'Show all courses',
          onAction: () => setState(() {
            _search.clear();
            _term = const AllTerms();
          }),
        );
      }
      return ListView.separated(
        padding: padding,
        itemCount: shown.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, i) => _CourseCard(course: shown[i]),
      );
    }
    return ReorderableListView.builder(
      padding: padding,
      buildDefaultDragHandles: false,
      itemCount: ordered.length,
      onReorderItem: (from, to) =>
          ref.read(courseOrderProvider.notifier).move(ordered, from, to),
      proxyDecorator: (child, _, _) => Material(
        type: MaterialType.transparency,
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        child: child,
      ),
      itemBuilder: (context, i) => Padding(
        key: ValueKey(ordered[i].id),
        padding: const EdgeInsets.only(bottom: 8),
        child: _CourseCard(
          course: ordered[i],
          handle: ReorderableDragStartListener(
            index: i,
            child: Tooltip(
              message: 'Drag to reorder',
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(
                    Icons.drag_indicator,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The search box and the semester filter, side by side.
class _Finder extends StatelessWidget {
  const _Finder({
    required this.controller,
    required this.filters,
    required this.term,
    required this.onChanged,
    required this.onTerm,
  });

  final TextEditingController controller;
  final List<TermFilter> filters;
  final TermFilter term;
  final VoidCallback onChanged;
  final ValueChanged<TermFilter> onTerm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final search = SizedBox(
      height: 40,
      child: TextField(
        controller: controller,
        onChanged: (_) => onChanged(),
        style: theme.textTheme.bodyMedium,
        decoration: InputDecoration(
          isDense: true,
          hintText: 'Search your courses',
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    controller.clear();
                    onChanged();
                  },
                ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
        ),
      ),
    );
    // Only when the names say which semester they are in.
    if (filters.length < 2) return search;
    return Row(
      children: [
        Expanded(child: search),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 200),
          child: MenuAnchor(
            menuChildren: [
              for (final f in filters)
                MenuItemButton(
                  leadingIcon: Icon(f == term ? Icons.check : null, size: 18),
                  onPressed: () => onTerm(f),
                  child: Text(f.label),
                ),
            ],
            builder: (context, controller, _) => SizedBox(
              height: 40,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  textStyle: theme.textTheme.labelLarge?.copyWith(height: 1.2),
                ),
                onPressed: () =>
                    controller.isOpen ? controller.close() : controller.open(),
                icon: const Icon(Icons.filter_list, size: 18),
                label: Text(
                  term is AllTerms ? 'Semester' : term.label,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CourseCard extends ConsumerWidget {
  const _CourseCard({required this.course, this.handle});

  final Course course;

  /// The drag handle, when the list can be reordered.
  final Widget? handle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final color = courseColor(course.color, theme.colorScheme.primary);
    final lectures = ref.watch(lecturesProvider(course.id)).value;

    final code = course.code;
    // The course colour as a quiet spine, toned towards the palette so stock
    // colours don't clash with it.
    final spine = Color.lerp(color, theme.colorScheme.primary, 0.35)!;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/courses/${Uri.encodeComponent(course.id)}'),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 4, color: spine),
              if (handle != null) Center(child: handle),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Flexible(
                            child: Text(
                              course.name,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: theme.colorScheme.onSurface,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (code != null && code.isNotEmpty) ...[
                            const SizedBox(width: 10),
                            Text(
                              code,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 16,
                        runSpacing: 2,
                        children: [
                          if (lectures != null)
                            Text(
                              lectureSummary(lectures),
                              style: theme.textTheme.bodySmall,
                            ),
                          _SourceLabel(course: course),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Center(
                child: ProcessCourseButton(course: course, lectures: lectures),
              ),
              if (chatEnabled)
                Center(
                  child: IconButton(
                    tooltip: 'Ask about ${course.name}',
                    icon: const Icon(Icons.forum_outlined),
                    onPressed: () => context.push(
                      '/courses/${Uri.encodeComponent(course.id)}/chat',
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Icon(
                  Icons.chevron_right,
                  color: theme.colorScheme.outline,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// e.g. "5 lectures · 2 processing · 1 failed".
String lectureSummary(List<Lecture> lectures) {
  int count(bool Function(Lecture) test) => lectures.where(test).length;
  final active = count(
    (l) =>
        l.status == LectureStatus.queued ||
        l.status == LectureStatus.processing,
  );
  final failed = count((l) => l.status == LectureStatus.failed);
  return [
    lectures.length == 1 ? '1 lecture' : '${lectures.length} lectures',
    if (active > 0) '$active processing',
    if (failed > 0) '$failed failed',
  ].join(' · ');
}

/// "From Moodle" / "From folder …": ties each course to its source.
class _SourceLabel extends StatelessWidget {
  const _SourceLabel({required this.course});

  final Course course;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, text) = switch (course.source) {
      CourseSource.moodle => (Icons.school_outlined, 'From Moodle'),
      CourseSource.folder => (
        Icons.cloud_sync_outlined,
        course.folderPath == null
            ? 'From a synced folder'
            : 'From folder ${_lastPart(course.folderPath!)}',
      ),
      CourseSource.manual => (Icons.edit_outlined, 'Added by hand'),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium,
          ),
        ),
      ],
    );
  }

  static String _lastPart(String path) {
    final parts = path.split(RegExp(r'[\\/]')).where((p) => p.isNotEmpty);
    return parts.isEmpty ? path : '“${parts.last}”';
  }
}
