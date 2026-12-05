import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/drift_lecture_sink.dart';
import 'package:study_app/core/db/repositories/drift_courses_repository.dart';
import 'package:study_app/core/db/repositories/drift_notes_repository.dart';
import 'package:study_app/core/db/repositories/drift_quiz_repository.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/models/note.dart';
import 'package:study_app/core/models/quiz.dart';
import 'package:study_app/core/worker_client/worker_models.dart';

void main() {
  late AppDatabase db;
  late DriftLectureSink sink;
  final now = DateTime.utc(2026, 12, 5, 15);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    sink = DriftLectureSink(db, clock: () => now);
    await db
        .into(db.lectures)
        .insert(
          LecturesCompanion.insert(
            id: 'l1',
            courseId: 'c1',
            sourceFileId: 's1',
            title: 'L5.pdf',
            outputLanguage: 'en',
          ),
        );
  });
  tearDown(() => db.close());

  Future<LectureRow> lecture() => db.select(db.lectures).getSingle();

  WorkerJob job(WorkerJobStatus status) => WorkerJob(
    jobId: 'j1',
    lectureId: 'l1',
    status: status,
    stage: WorkerJobStage.generatingNotes,
    progress: 0.5,
  );

  Note note(String id) => Note(
    id: id,
    lectureId: 'l1',
    language: 'en',
    content: const NoteContent(
      summary: CitedText(text: 'Heaps.'),
      sections: [
        NoteSection(
          id: 's1',
          heading: 'What is a heap?',
          bullets: [NoteBullet(id: 's1b1', text: 'A tree.')],
        ),
      ],
    ),
    verified: true,
    model: 'claude-sonnet-5-5',
    generatedAt: now,
  );

  Map<String, Object?> card(String id) => {
    'id': id,
    'lecture_id': 'l1',
    'course_id': 'c1',
    'front': 'Q $id',
    'back': 'A',
    'concept_id': 'k1',
    'bloom_level': 'understand',
    'citations': [
      {'lecture_id': 'l1', 'slide': 18},
    ],
  };

  QuizQuestion question(String id) => QuizQuestion(
    id: id,
    lectureId: 'l1',
    courseId: 'c1',
    question: 'Where is the min?',
    options: const [
      QuizOption(id: 'a', text: 'root'),
      QuizOption(id: 'b', text: 'leaf'),
    ],
    correctOptionId: 'a',
    explanation: 'Heap property.',
    topic: 'Heaps',
  );

  const info = WorkerLectureInfo(
    id: 'l1',
    outputLanguage: 'en',
    suggestedTitle: 'Heaps and Priority Queues',
    sourceLanguage: 'ro',
    slideCount: 34,
    estimatedMinutes: 68,
  );

  test('queued: the app change is marked dirty for sync', () async {
    await sink.lectureQueued('l1', 'j1');
    final row = await lecture();
    expect(row.status, 'queued');
    expect(row.jobId, 'j1');
    expect(row.dirty, isTrue);
    expect(row.updatedAt.toUtc(), now);
  });

  test('progress moves queued to processing, never back from ready', () async {
    await sink.lectureQueued('l1', 'j1');
    await sink.lectureProgress('l1', job(WorkerJobStatus.processing));
    expect((await lecture()).status, 'processing');

    await (db.update(db.lectures)..where((l) => l.id.equals('l1'))).write(
      const LecturesCompanion(status: Value('ready')),
    );
    await sink.lectureProgress('l1', job(WorkerJobStatus.processing));
    expect((await lecture()).status, 'ready');
  });

  test('failed stores the error code without marking the row dirty', () async {
    await sink.lectureFailed(
      'l1',
      const WorkerException('extraction_failed', 'Corrupt PDF'),
    );
    final row = await lecture();
    expect(row.status, 'failed');
    expect(row.errorCode, 'extraction_failed');
    expect(row.dirty, isFalse);
  });

  test(
    'ready stores lecture fields and results, readable by the repositories',
    () async {
      await sink.lectureReady(
        lecture: info,
        note: note('n1'),
        flashcards: [card('f1'), card('f2')],
        quiz: [question('q1')],
      );

      final l = (await DriftCoursesRepository(
        db,
      ).watchLectures('c1').first).single;
      expect(l.status, LectureStatus.ready);
      expect(l.estimatedMinutes, 68);
      expect(l.suggestedTitle, 'Heaps and Priority Queues');
      expect(l.title, 'L5.pdf', reason: 'the app owns the title');
      expect(l.processedAt, now);

      final n = await DriftNotesRepository(db).watchNote('l1').first;
      expect(n!.content.summary!.text, 'Heaps.');
      expect(n.content.sections.single.bullets.single.text, 'A tree.');

      final cards = await db.select(db.flashcards).get();
      expect(cards.map((c) => c.id), unorderedEquals(['f1', 'f2']));
      expect(cards.first.citations, contains('"slide":18'));
      expect(
        cards.every((c) => !c.dirty),
        isTrue,
        reason: 'worker data is never pushed',
      );

      final qs = await DriftQuizRepository(db)
          .watchLectureQuestions('l1')
          .first;
      expect(qs.single.isAnswerable, isTrue);
    },
  );

  test(
    're-processing soft-deletes the old cards, questions and note',
    () async {
      await sink.lectureReady(
        lecture: info,
        note: note('n1'),
        flashcards: [card('f1'), card('f2')],
        quiz: [question('q1')],
      );
      await sink.lectureReady(
        lecture: info,
        note: note('n2'),
        flashcards: [card('f3')],
        quiz: [question('q2')],
      );

      final live = await (db.select(
        db.flashcards,
      )..where((f) => f.deletedAt.isNull())).get();
      expect(live.map((c) => c.id), ['f3']);
      expect(await db.select(db.flashcards).get(), hasLength(3));
      expect(
        (await DriftQuizRepository(
          db,
        ).watchLectureQuestions('l1').first).map((q) => q.id),
        ['q2'],
      );
      expect((await DriftNotesRepository(db).watchNote('l1').first)!.id, 'n2');
    },
  );

  test(
    'flashcards with a missing id are skipped instead of crashing',
    () async {
      await sink.lectureReady(
        lecture: info,
        note: note('n1'),
        flashcards: [
          {'front': 'no id'},
          card('f1'),
        ],
        quiz: const [],
      );
      expect((await db.select(db.flashcards).get()).map((c) => c.id), ['f1']);
    },
  );

  test('a duplicate moves its files to the original and is soft-deleted in one write (#140)', () async {
    for (final (id, lecture) in [('s1', 'l1'), ('s2', 'l1'), ('s0', 'l0')]) {
      await db
          .into(db.sourceFiles)
          .insert(
            SourceFilesCompanion.insert(
              id: id,
              courseId: 'c1',
              lectureId: Value(lecture),
              origin: 'folder',
              fileName: '$id.pdf',
              mimeType: 'application/pdf',
              sizeBytes: 1,
              sha256: id,
              fileModifiedAt: now,
            ),
          );
    }
    await sink.lectureDuplicate('l1', 'l0');

    final row = await lecture();
    expect(row.status, 'duplicate');
    expect(row.duplicateOf, 'l0');
    expect(row.deletedAt, now);
    expect(row.dirty, isTrue);
    final files = await db.select(db.sourceFiles).get();
    expect(
      {for (final f in files) f.id: f.lectureId},
      {'s1': 'l0', 's2': 'l0', 's0': 'l0'},
    );
    expect(
      files
          .where((f) => f.id != 's0')
          .every((f) => f.dirty && f.updatedAt == now),
      isTrue,
    );
  });
}
