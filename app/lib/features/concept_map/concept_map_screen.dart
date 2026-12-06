import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/citation.dart';
import '../courses/data/courses_providers.dart';
import '../courses/widgets/state_views.dart';
import '../notes/widgets/citation_dialog.dart';
import 'data/concept_graph.dart';
import 'data/concept_map_providers.dart';

/// The course's knowledge graph (#316): one column per lecture, a card per key concept,
/// arrows for "learn this first", dashed lines for "part of", plain lines for "related".
/// Tapping a concept shows its explanation, sources and neighbours.
class ConceptMapScreen extends ConsumerStatefulWidget {
  const ConceptMapScreen({super.key, required this.courseId});

  final String courseId;

  @override
  ConsumerState<ConceptMapScreen> createState() => _ConceptMapScreenState();
}

const _columnWidth = 220.0;
const _columnGap = 90.0;
const _nodeHeight = 58.0;
const _rowGap = 18.0;
const _top = 52.0;
const _padding = 24.0;

class _ConceptMapScreenState extends ConsumerState<ConceptMapScreen> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final course = ref.watch(courseProvider(widget.courseId));
    final graph = ref.watch(conceptGraphProvider(widget.courseId));
    final title = switch (course) {
      AsyncData(value: final c?) => 'Concept map · ${c.name}',
      _ => 'Concept map',
    };

    final Widget body = switch (graph) {
      AsyncError() => ErrorView(
        what: 'the concept map',
        onRetry: () => ref.invalidate(lecturesProvider(widget.courseId)),
      ),
      AsyncData(value: final g) when g.isEmpty => const MessageView(
        icon: Icons.account_tree_outlined,
        title: 'No concepts yet',
        message:
            'The map shows the key concepts of processed lectures and how they '
            'connect. Process a lecture to see it here.',
      ),
      AsyncData(value: final g) => _map(context, g),
      _ => const LoadingView(),
    };

    return Scaffold(
      appBar: AppBar(title: Text(title, overflow: TextOverflow.ellipsis)),
      body: body,
    );
  }

  Widget _map(BuildContext context, ConceptGraph graph) {
    final positions = <String, Rect>{};
    var tallest = 0;
    for (final (i, lecture) in graph.lectures.indexed) {
      final column = graph.column(lecture.id);
      tallest = math.max(tallest, column.length);
      for (final (j, node) in column.indexed) {
        positions[node.id] = Rect.fromLTWH(
          _padding + i * (_columnWidth + _columnGap),
          _top + j * (_nodeHeight + _rowGap),
          _columnWidth,
          _nodeHeight,
        );
      }
    }
    final size = Size(
      _padding * 2 +
          graph.lectures.length * _columnWidth +
          math.max(0, graph.lectures.length - 1) * _columnGap,
      _top + tallest * (_nodeHeight + _rowGap) + _padding,
    );
    final selected = _selected;
    final near = selected == null
        ? const <String>{}
        : {
            selected,
            for (final e in graph.edges)
              if (e.from == selected) e.to else if (e.to == selected) e.from,
          };
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Legend(linkCount: graph.edges.length),
        const Divider(height: 1),
        Expanded(
          child: InteractiveViewer(
            constrained: false,
            minScale: 0.4,
            maxScale: 2,
            boundaryMargin: const EdgeInsets.all(200),
            child: SizedBox.fromSize(
              size: size,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _EdgePainter(
                        edges: graph.edges,
                        positions: positions,
                        selected: selected,
                        line: scheme.outline,
                        highlight: scheme.primary,
                      ),
                    ),
                  ),
                  for (final (i, lecture) in graph.lectures.indexed)
                    Positioned(
                      left: _padding + i * (_columnWidth + _columnGap),
                      top: 12,
                      width: _columnWidth,
                      child: Text(
                        lecture.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  for (final node in graph.nodes.values)
                    if (positions[node.id] case final rect?)
                      Positioned.fromRect(
                        rect: rect,
                        child: _NodeCard(
                          node: node,
                          selected: node.id == selected,
                          dimmed: selected != null && !near.contains(node.id),
                          onTap: () {
                            setState(() => _selected = node.id);
                            _showDetails(context, graph, node);
                          },
                        ),
                      ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showDetails(
    BuildContext context,
    ConceptGraph graph,
    ConceptNode node,
  ) async {
    final titles = {for (final l in graph.lectures) l.id: l.title};
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => _Details(
        node: node,
        graph: graph,
        lectureTitles: titles,
        onOpenLecture: (lectureId) {
          Navigator.of(sheet).pop();
          context.go(
            '/courses/${Uri.encodeComponent(widget.courseId)}'
            '/lectures/${Uri.encodeComponent(lectureId)}',
          );
        },
        onSelect: (other) {
          Navigator.of(sheet).pop();
          setState(() => _selected = other.id);
          _showDetails(context, graph, other);
        },
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.linkCount});

  final int linkCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget item(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(text, style: style),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Wrap(
        spacing: 18,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          item(Icons.arrow_right_alt, 'Learn first'),
          item(Icons.more_horiz, 'Part of'),
          item(Icons.horizontal_rule, 'Related'),
          if (linkCount == 0)
            Text(
              'No links yet: they appear for lectures processed with the '
              'newest version.',
              style: style,
            )
          else
            Text(
              'Tap a concept for its explanation and sources.',
              style: style,
            ),
        ],
      ),
    );
  }
}

class _NodeCard extends StatelessWidget {
  const _NodeCard({
    required this.node,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });

  final ConceptNode node;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shared = node.lectureIds.length > 1;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 150),
      opacity: dimmed ? 0.35 : 1,
      child: Material(
        color: selected ? scheme.primaryContainer : scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? scheme.primary : scheme.outlineVariant,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    node.term,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                if (shared)
                  Tooltip(
                    message: 'Taught in ${node.lectureIds.length} lectures',
                    child: Icon(
                      Icons.layers_outlined,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({
    required this.node,
    required this.graph,
    required this.lectureTitles,
    required this.onOpenLecture,
    required this.onSelect,
  });

  final ConceptNode node;
  final ConceptGraph graph;
  final Map<String, String> lectureTitles;
  final void Function(String lectureId) onOpenLecture;
  final void Function(ConceptNode node) onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget section(String label, List<ConceptNode> items) => items.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final other in items)
                      ActionChip(
                        label: Text(other.term),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => onSelect(other),
                      ),
                  ],
                ),
              ],
            ),
          );

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(node.term, style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final id in node.lectureIds)
                    ActionChip(
                      avatar: const Icon(Icons.description_outlined, size: 16),
                      label: Text(lectureTitles[id] ?? 'Lecture'),
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Open the notes',
                      onPressed: () => onOpenLecture(id),
                    ),
                ],
              ),
              if (node.explanation.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                SelectableText(node.explanation),
              ],
              section('Learn first', graph.buildsOn(node.id)),
              section('Needed for', graph.neededFor(node.id)),
              section('Related', graph.related(node.id)),
              if (node.citations.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text('Sources', style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final c in node.citations)
                      ActionChip(
                        avatar: Icon(
                          c.slide != null ? Icons.slideshow : Icons.play_circle,
                          size: 16,
                        ),
                        label: Text(_sourceLabel(c, lectureTitles)),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => showCitationDialog(context, c),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _sourceLabel(Citation c, Map<String, String> titles) {
    final title = titles[c.lectureId];
    return title == null ? c.label : '$title · ${c.label}';
  }
}

/// Draws the links behind the cards. Prerequisite: arrow towards what builds on it. Part of:
/// dashed line. Related: plain line. The selected concept's links are highlighted.
class _EdgePainter extends CustomPainter {
  _EdgePainter({
    required this.edges,
    required this.positions,
    required this.selected,
    required this.line,
    required this.highlight,
  });

  final List<ConceptEdge> edges;
  final Map<String, Rect> positions;
  final String? selected;
  final Color line;
  final Color highlight;

  @override
  void paint(Canvas canvas, Size size) {
    for (final edge in edges) {
      final a = positions[edge.from];
      final b = positions[edge.to];
      if (a == null || b == null) continue;
      final active =
          selected != null && (edge.from == selected || edge.to == selected);
      final paint = Paint()
        ..color = active
            ? highlight
            : line.withValues(alpha: selected == null ? 0.8 : 0.25)
        ..strokeWidth = active ? 2.2 : 1.4
        ..style = PaintingStyle.stroke;

      final Offset start;
      final Offset end;
      final Path path;
      if ((a.center.dx - b.center.dx).abs() < 1) {
        // Same column: a bow on the right side.
        start = a.centerRight;
        end = b.centerRight;
        final bow = 40 + (a.center.dy - b.center.dy).abs() * 0.15;
        path = Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(
            start.dx + bow,
            start.dy,
            end.dx + bow,
            end.dy,
            end.dx,
            end.dy,
          );
      } else {
        final leftToRight = a.center.dx < b.center.dx;
        start = leftToRight ? a.centerRight : a.centerLeft;
        end = leftToRight ? b.centerLeft : b.centerRight;
        final mid = (start.dx + end.dx) / 2;
        path = Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(mid, start.dy, mid, end.dy, end.dx, end.dy);
      }

      if (edge.type == ConceptEdgeType.partOf) {
        _dashed(canvas, path, paint);
      } else {
        canvas.drawPath(path, paint);
      }
      if (edge.type == ConceptEdgeType.prerequisite) {
        _arrowHead(canvas, path, paint);
      }
    }
  }

  void _dashed(Canvas canvas, Path path, Paint paint) {
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 10) {
        canvas.drawPath(
          metric.extractPath(d, math.min(d + 5, metric.length)),
          paint,
        );
      }
    }
  }

  void _arrowHead(Canvas canvas, Path path, Paint paint) {
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.last;
    final ui.Tangent? tip = metric.getTangentForOffset(metric.length);
    if (tip == null) return;
    final angle = math.atan2(tip.vector.dy, tip.vector.dx);
    const length = 9.0;
    final head = Path()
      ..moveTo(tip.position.dx, tip.position.dy)
      ..lineTo(
        tip.position.dx - length * math.cos(angle - 0.45),
        tip.position.dy - length * math.sin(angle - 0.45),
      )
      ..moveTo(tip.position.dx, tip.position.dy)
      ..lineTo(
        tip.position.dx - length * math.cos(angle + 0.45),
        tip.position.dy - length * math.sin(angle + 0.45),
      );
    canvas.drawPath(head, paint);
  }

  @override
  bool shouldRepaint(_EdgePainter old) =>
      old.edges != edges ||
      old.positions != positions ||
      old.selected != selected ||
      old.line != line ||
      old.highlight != highlight;
}
