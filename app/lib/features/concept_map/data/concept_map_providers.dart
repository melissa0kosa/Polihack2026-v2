import 'package:drift/drift.dart' hide Column;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/database.dart';
import '../../../core/models/lecture.dart';
import '../../../core/models/note.dart';
import '../../courses/data/courses_providers.dart';
import '../../notes/data/notes_providers.dart';
import 'concept_graph.dart';

/// The course's live concept links from the local database (synced from Supabase, #315).
final conceptLinksProvider =
    StreamProvider.family<List<ConceptLinkData>, String>((ref, courseId) {
      final db = ref.watch(appDatabaseProvider);
      final query = db.select(db.conceptLinks)
        ..where((l) => l.courseId.equals(courseId) & l.deletedAt.isNull());
      return query.watch().map(
        (rows) => [
          for (final r in rows)
            ConceptLinkData(
              fromLectureId: r.fromLectureId,
              fromConceptId: r.fromConceptId,
              toLectureId: r.toLectureId,
              toConceptId: r.toConceptId,
              type: r.type,
            ),
        ],
      );
    });

/// The course's concept map: ready lectures, their notes' key concepts and the links.
final conceptGraphProvider = Provider.family<AsyncValue<ConceptGraph>, String>((
  ref,
  courseId,
) {
  final lectures = ref.watch(lecturesProvider(courseId));
  final links = ref.watch(conceptLinksProvider(courseId));
  if (lectures is AsyncError) {
    return AsyncError(lectures.error!, lectures.stackTrace!);
  }
  final list = lectures.value;
  if (list == null) return const AsyncLoading();

  final notes = <String, Note>{};
  for (final l in list.where((l) => l.status == LectureStatus.ready)) {
    final note = ref.watch(noteProvider(l.id));
    if (note is AsyncLoading && !note.hasValue) return const AsyncLoading();
    if (note.value case final n?) notes[l.id] = n;
  }
  return AsyncData(
    ConceptGraph.build(
      lectures: list,
      notes: notes,
      // Links still loading or failing: the concepts are shown without them.
      links: links.value ?? const [],
    ),
  );
});
