import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/models/citation.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/models/note.dart';
import 'package:study_app/features/concept_map/concept_map_screen.dart';
import 'package:study_app/features/concept_map/data/concept_graph.dart';
import 'package:study_app/features/concept_map/data/concept_map_providers.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';

Lecture lecture(
  String id,
  int order, {
  LectureStatus status = LectureStatus.ready,
}) => Lecture(
  id: id,
  courseId: 'c',
  sourceFileId: 'f-$id',
  title: 'Lecture $id',
  orderIndex: order,
  status: status,
  outputLanguage: 'en',
);

Note note(String lectureId, List<(String, String)> concepts) => Note(
  id: 'n-$lectureId',
  lectureId: lectureId,
  language: 'en',
  content: NoteContent(
    keyConcepts: [
      for (final (id, term) in concepts)
        KeyConcept(
          id: id,
          term: term,
          explanation: '$term explained.',
          citations: [Citation(lectureId: lectureId, slide: 2)],
        ),
    ],
  ),
  verified: true,
  model: 'test',
  generatedAt: DateTime.utc(2026, 12, 6),
);

ConceptLinkData link(String fl, String fc, String tl, String tc, String type) =>
    ConceptLinkData(
      fromLectureId: fl,
      fromConceptId: fc,
      toLectureId: tl,
      toConceptId: tc,
      type: type,
    );

/// Heaps (lecture 1): heap, sift down. Sorting (lecture 2): heap sort, heap (again).
ConceptGraph sample({List<ConceptLinkData>? links}) => ConceptGraph.build(
  lectures: [
    lecture('l2', 1),
    lecture('l1', 0),
    lecture('l3', 2, status: LectureStatus.processing),
  ],
  notes: {
    'l1': note('l1', [('k1', 'Binary heap'), ('k2', 'Sift down')]),
    'l2': note('l2', [('k1', 'Heap sort'), ('k2', 'Heap')]),
    'l3': note('l3', [('k1', 'Not ready yet')]),
  },
  links:
      links ??
      [
        link(
          'l1',
          'k2',
          'l2',
          'k1',
          'prerequisite',
        ), // sift down before heap sort
        link(
          'l2',
          'k2',
          'l1',
          'k1',
          'same_as',
        ), // "Heap" in l2 is "Binary heap" in l1
        link(
          'l2',
          'k1',
          'l2',
          'k2',
          'part_of',
        ), // heap sort part of heap (test only)
        link('l1', 'k1', 'l1', 'k2', 'related'),
        link('l1', 'k1', 'l1', 'k2', 'related'), // duplicate
        link('l1', 'k9', 'l2', 'k1', 'prerequisite'), // dangling concept
        link('l3', 'k1', 'l2', 'k1', 'prerequisite'), // lecture not ready
      ],
);

void main() {
  group('ConceptGraph.build', () {
    test('columns are the ready lectures in course order', () {
      final g = sample();
      expect(g.lectures.map((l) => l.id), ['l1', 'l2']);
      expect(g.column('l1').map((n) => n.term), ['Binary heap', 'Sift down']);
    });

    test('same_as concepts are one node in the earliest lecture', () {
      final g = sample();
      final heap = g.nodes['l1/k1']!;
      expect(heap.lectureIds, ['l1', 'l2']);
      expect(g.nodes.containsKey('l2/k2'), isFalse);
      expect(g.column('l2').map((n) => n.term), ['Heap sort']);
      expect(heap.citations, hasLength(2));
    });

    test(
      'edges: merged ends, no duplicates, no dangling or not-ready links',
      () {
        final g = sample();
        expect(
          [for (final e in g.edges) '${e.from}>${e.to}:${e.type.name}'],
          [
            'l1/k2>l2/k1:prerequisite',
            'l2/k1>l1/k1:partOf', // l2/k2 merged into l1/k1
            'l1/k1>l1/k2:related',
          ],
        );
        expect(g.buildsOn('l2/k1').map((n) => n.term), [
          'Sift down',
          'Binary heap',
        ]);
        expect(g.neededFor('l1/k2').map((n) => n.term), ['Heap sort']);
        expect(g.related('l1/k2').map((n) => n.term), ['Binary heap']);
      },
    );

    test('without links the concepts are still on the map', () {
      final g = sample(links: const []);
      expect(g.nodes, hasLength(4));
      expect(g.edges, isEmpty);
    });

    test('empty when no lecture is ready', () {
      final g = ConceptGraph.build(
        lectures: [lecture('l1', 0, status: LectureStatus.pending)],
        notes: const {},
        links: const [],
      );
      expect(g.isEmpty, isTrue);
    });
  });

  group('ConceptMapScreen', () {
    Future<void> pump(WidgetTester tester, ConceptGraph graph) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            courseProvider('c').overrideWith((ref) => Stream.value(null)),
            conceptGraphProvider('c').overrideWithValue(AsyncData(graph)),
          ],
          child: const MaterialApp(home: ConceptMapScreen(courseId: 'c')),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('draws lectures and concepts; a concept shows its neighbours', (
      tester,
    ) async {
      await pump(tester, sample());
      expect(find.text('Lecture l1'), findsOneWidget);
      expect(find.text('Heap sort'), findsOneWidget);
      expect(find.text('Learn first'), findsOneWidget); // legend
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Heap sort'));
      await tester.pumpAndSettle();
      expect(find.text('Heap sort explained.'), findsOneWidget);
      expect(find.text('Learn first'), findsNWidgets(2)); // legend + details
      expect(find.widgetWithText(ActionChip, 'Sift down'), findsOneWidget);
      expect(find.widgetWithText(ActionChip, 'Lecture l2'), findsOneWidget);

      // Jump to a neighbour.
      await tester.tap(find.widgetWithText(ActionChip, 'Sift down'));
      await tester.pumpAndSettle();
      expect(find.text('Sift down explained.'), findsOneWidget);
      expect(find.text('Needed for'), findsOneWidget);
    });

    testWidgets('says when there are no links yet', (tester) async {
      await pump(tester, sample(links: const []));
      expect(find.textContaining('No links yet'), findsOneWidget);
    });

    testWidgets('empty course explains what the map is', (tester) async {
      await pump(
        tester,
        ConceptGraph.build(
          lectures: const [],
          notes: const {},
          links: const [],
        ),
      );
      expect(find.text('No concepts yet'), findsOneWidget);
    });
  });
}
