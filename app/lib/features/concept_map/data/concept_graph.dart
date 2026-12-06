import '../../../core/models/citation.dart';
import '../../../core/models/lecture.dart';
import '../../../core/models/note.dart';

/// A link between two key concepts, as stored in `concept_links` (contracts §2.16).
class ConceptLinkData {
  const ConceptLinkData({
    required this.fromLectureId,
    required this.fromConceptId,
    required this.toLectureId,
    required this.toConceptId,
    required this.type,
  });

  final String fromLectureId;
  final String fromConceptId;
  final String toLectureId;
  final String toConceptId;

  /// `prerequisite`, `part_of`, `related` or `same_as`.
  final String type;
}

/// One concept on the map. Concepts linked by `same_as` are one node, placed in the earliest
/// lecture that teaches it and listing every lecture that has it (contracts §2.16).
class ConceptNode {
  ConceptNode({
    required this.id,
    required this.term,
    required this.explanation,
    required this.lectureIds,
    required this.citations,
  });

  /// `<lecture id>/<concept id>` of the earliest lecture.
  final String id;
  final String term;
  final String explanation;

  /// Lectures that teach it, earliest first. The first one is its column.
  final List<String> lectureIds;
  final List<Citation> citations;
}

enum ConceptEdgeType { prerequisite, partOf, related }

/// A drawn link. For `prerequisite`, [from] must be understood before [to]; for `partOf`,
/// [from] is a part of [to].
class ConceptEdge {
  const ConceptEdge(this.from, this.to, this.type);

  final String from;
  final String to;
  final ConceptEdgeType type;
}

/// The course's concept map (#316).
class ConceptGraph {
  ConceptGraph({
    required this.lectures,
    required this.nodes,
    required this.edges,
  });

  /// Ready lectures with key concepts, in course order: the map's columns.
  final List<Lecture> lectures;
  final Map<String, ConceptNode> nodes;
  final List<ConceptEdge> edges;

  bool get isEmpty => nodes.isEmpty;

  /// Nodes placed in [lectureId]'s column, in the note's order.
  List<ConceptNode> column(String lectureId) => [
    for (final n in nodes.values)
      if (n.lectureIds.first == lectureId) n,
  ];

  /// What [nodeId] builds on: its prerequisites and the bigger ideas it is part of.
  List<ConceptNode> buildsOn(String nodeId) => [
    for (final e in edges)
      if (e.to == nodeId && e.type == ConceptEdgeType.prerequisite)
        nodes[e.from]!
      else if (e.from == nodeId && e.type == ConceptEdgeType.partOf)
        nodes[e.to]!,
  ];

  /// What builds on [nodeId].
  List<ConceptNode> neededFor(String nodeId) => [
    for (final e in edges)
      if (e.from == nodeId && e.type == ConceptEdgeType.prerequisite)
        nodes[e.to]!
      else if (e.to == nodeId && e.type == ConceptEdgeType.partOf)
        nodes[e.from]!,
  ];

  List<ConceptNode> related(String nodeId) => [
    for (final e in edges)
      if (e.type == ConceptEdgeType.related && e.from == nodeId)
        nodes[e.to]!
      else if (e.type == ConceptEdgeType.related && e.to == nodeId)
        nodes[e.from]!,
  ];

  /// Builds the map from the course's lectures, their notes and the concept links.
  ///
  /// Only `ready` lectures with a note count. Links to a concept a note no longer has, or to
  /// a lecture that is not ready, are skipped (contracts §2.16 "Dangling ids").
  factory ConceptGraph.build({
    required List<Lecture> lectures,
    required Map<String, Note> notes,
    required List<ConceptLinkData> links,
  }) {
    final ready =
        [
          for (final l in lectures)
            if (l.status == LectureStatus.ready &&
                (notes[l.id]?.content.keyConcepts.isNotEmpty ?? false))
              l,
        ]..sort((a, b) {
          final byOrder = a.orderIndex.compareTo(b.orderIndex);
          return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
        });
    final order = {for (final (i, l) in ready.indexed) l.id: i};

    // Every concept, by "<lecture>/<concept>".
    final concepts = <String, KeyConcept>{};
    final lectureOf = <String, String>{};
    for (final l in ready) {
      for (final k in notes[l.id]!.content.keyConcepts) {
        if (k.id.isEmpty || k.term.trim().isEmpty) continue;
        final key = '${l.id}/${k.id}';
        concepts[key] = k;
        lectureOf[key] = l.id;
      }
    }

    // same_as merges concepts (union-find); the earliest lecture's concept represents them.
    final parent = {for (final k in concepts.keys) k: k};
    String find(String k) {
      while (parent[k] != k) {
        parent[k] = parent[parent[k]!]!;
        k = parent[k]!;
      }
      return k;
    }

    int rank(String k) => order[lectureOf[k]]!;
    final valid = [
      for (final link in links)
        if (concepts.containsKey(
              '${link.fromLectureId}/${link.fromConceptId}',
            ) &&
            concepts.containsKey('${link.toLectureId}/${link.toConceptId}'))
          link,
    ];
    for (final link in valid.where((l) => l.type == 'same_as')) {
      final a = find('${link.fromLectureId}/${link.fromConceptId}');
      final b = find('${link.toLectureId}/${link.toConceptId}');
      if (a == b) continue;
      if (rank(a) <= rank(b)) {
        parent[b] = a;
      } else {
        parent[a] = b;
      }
    }

    final nodes = <String, ConceptNode>{};
    for (final key in concepts.keys) {
      final root = find(key);
      final concept = concepts[key]!;
      final node = nodes[root];
      if (node == null) {
        final rootConcept = concepts[root]!;
        nodes[root] = ConceptNode(
          id: root,
          term: rootConcept.term,
          explanation: rootConcept.explanation,
          lectureIds: [lectureOf[root]!],
          citations: [...rootConcept.citations],
        );
      }
      if (key != root) {
        final n = nodes[root]!;
        if (!n.lectureIds.contains(lectureOf[key])) {
          n.lectureIds.add(lectureOf[key]!);
        }
        n.citations.addAll(concept.citations);
      }
    }
    for (final n in nodes.values) {
      n.lectureIds.sort((a, b) => order[a]!.compareTo(order[b]!));
    }

    final seen = <String>{};
    final edges = <ConceptEdge>[];
    for (final link in valid) {
      final type = switch (link.type) {
        'prerequisite' => ConceptEdgeType.prerequisite,
        'part_of' => ConceptEdgeType.partOf,
        'related' => ConceptEdgeType.related,
        _ => null,
      };
      if (type == null) continue;
      final from = find('${link.fromLectureId}/${link.fromConceptId}');
      final to = find('${link.toLectureId}/${link.toConceptId}');
      if (from == to) continue;
      final key = type == ConceptEdgeType.related
          ? ([from, to]..sort()).join('|')
          : '$from|$to';
      if (seen.add('$type|$key')) edges.add(ConceptEdge(from, to, type));
    }

    return ConceptGraph(lectures: ready, nodes: nodes, edges: edges);
  }
}
