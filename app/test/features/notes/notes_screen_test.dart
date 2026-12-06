import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/models/note.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/notes/data/demo_notes.dart';
import 'package:study_app/features/notes/data/notes_providers.dart';
import 'package:study_app/features/notes/data/notes_repository.dart';
import 'package:study_app/features/notes/data/slide_image_loader.dart';
import 'package:study_app/features/notes/widgets/note_view.dart';

const course = Course(id: 'c', name: 'Algorithms');

Lecture lecture(String id, LectureStatus status, {String? errorCode}) =>
    Lecture(
      id: id,
      courseId: 'c',
      sourceFileId: 'f-$id',
      title: '$id.pdf',
      orderIndex: 0,
      status: status,
      outputLanguage: 'en',
      slideCount: 34,
      estimatedMinutes: 68,
      errorCode: errorCode,
    );

/// A valid 1×1 PNG.
final pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class FakeSlideLoader implements SlideImageLoader {
  FakeSlideLoader(this.bytes);

  final Uint8List? bytes;
  final requests = <(String, int)>[];

  @override
  Future<Uint8List?> load(String lectureId, int slide) async {
    requests.add((lectureId, slide));
    return bytes;
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late InMemoryCoursesRepository courses;
  late InMemoryNotesRepository notes;
  late FakeSlideLoader slides;

  setUp(() {
    courses = InMemoryCoursesRepository(
      courses: const [course],
      lectures: [
        lecture('ready', LectureStatus.ready),
        lecture('busy', LectureStatus.processing),
        lecture('broken', LectureStatus.failed, errorCode: 'extraction_failed'),
        lecture('nonote', LectureStatus.ready),
      ],
    );
    notes = InMemoryNotesRepository([demoNote('ready'), demoNote('busy')]);
    slides = FakeSlideLoader(null);
  });
  tearDown(() async {
    await courses.dispose();
    await notes.dispose();
  });

  Future<void> pumpAt(
    WidgetTester tester,
    String location, {
    List<Object> extra = const [],
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          coursesRepositoryProvider.overrideWithValue(courses),
          notesRepositoryProvider.overrideWithValue(notes),
          slideImageLoaderProvider.overrideWithValue(slides),
          ...extra,
        ].cast(),
        child: StudyApp(initialLocation: location),
      ),
    );
    await settle(tester);
  }

  testWidgets('opening a lecture from the course shows its notes', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/c');
    await tester.tap(find.text('ready.pdf'));
    await settle(tester);

    expect(find.byType(NoteView), findsOneWidget);
    expect(find.text('Summary'), findsOneWidget);
    expect(find.text('What is a heap?'), findsOneWidget);
    expect(find.text('34 slides · ~68 min to study'), findsOneWidget);
  });

  testWidgets('renders every part of the note', (tester) async {
    await pumpAt(tester, '/courses/c/lectures/ready');
    final list = find.byType(Scrollable).last;

    for (final text in [
      'Summary',
      'What is a heap?',
      'Array representation',
      'Key concepts',
      'Heap property',
      'Glossary',
      'Likely exam topics',
      'Time complexity of insert and extract-min',
    ]) {
      await tester.scrollUntilVisible(find.text(text), 300, scrollable: list);
      expect(find.text(text), findsOneWidget, reason: text);
    }
    // Original-language glossary term and an unverified bullet marker.
    await tester.scrollUntilVisible(
      find.textContaining('cernere în jos', findRichText: true),
      300,
      scrollable: list,
    );
    await tester.scrollUntilVisible(
      find.textContaining('Some points could not be checked'),
      -300,
      scrollable: list,
    );
    await tester.scrollUntilVisible(
      find.byTooltip('Not verified against the source'),
      300,
      scrollable: list,
    );
  });

  testWidgets('citation chip opens the source with its quote', (tester) async {
    slides = FakeSlideLoader(pngBytes);
    await pumpAt(tester, '/courses/c/lectures/ready');

    await tester.scrollUntilVisible(
      find.text('Slide 5 · 30:34'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Slide 5 · 30:34'));
    await settle(tester);

    final dialog = find.byType(Dialog);
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('Slide 5 · 30:34')),
      findsOneWidget,
    );
    expect(find.text('Recording 30:34 – 31:12'), findsOneWidget);
    expect(find.text('“A heap is a complete binary tree”'), findsOneWidget);
    // No slide picture in the dialog: the quote is the proof.
    expect(slides.requests, isEmpty);
    expect(find.byType(Image), findsNothing);

    await tester.tap(find.text('Close'));
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('slide without an image shows no empty preview box', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/c/lectures/ready');
    await tester.tap(find.text('Slide 2'));
    await settle(tester);
    final dialog = find.byType(Dialog);
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('Slide 2')),
      findsOneWidget,
    );
    expect(find.textContaining('preview not available'), findsNothing);
    expect(
      find.descendant(of: dialog, matching: find.byType(AspectRatio)),
      findsNothing,
    );
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('processing lecture waits, then shows notes live', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/c/lectures/busy');
    expect(find.text('Notes are on the way'), findsOneWidget);
    expect(find.text('Processing'), findsOneWidget);

    courses.upsertLecture(lecture('busy', LectureStatus.ready));
    await settle(tester);
    expect(find.text('Notes are on the way'), findsNothing);
    expect(find.text('What is a heap?'), findsOneWidget);
  });

  testWidgets('failed lecture explains why', (tester) async {
    await pumpAt(tester, '/courses/c/lectures/broken');
    expect(find.text('No notes for this lecture'), findsOneWidget);
    expect(find.text('Failed: The file could not be read'), findsOneWidget);
  });

  testWidgets('ready lecture without a note yet', (tester) async {
    await pumpAt(tester, '/courses/c/lectures/nonote');
    expect(find.text('Notes are not here yet'), findsOneWidget);

    notes.put(demoNote('nonote'));
    await settle(tester);
    expect(find.text('Summary'), findsOneWidget);
  });

  testWidgets('unknown lecture shows not found', (tester) async {
    await pumpAt(tester, '/courses/c/lectures/nope');
    expect(find.text('Lecture not found'), findsOneWidget);
    await tester.tap(find.text('Back to the course'));
    await settle(tester);
    expect(find.text('ready.pdf'), findsOneWidget);
  });

  testWidgets('error loading the note offers retry', (tester) async {
    await pumpAt(
      tester,
      '/courses/c/lectures/ready',
      extra: [
        noteProvider('ready')
            .overrideWith((ref) => Stream<Note?>.error(Exception('db'))),
      ],
    );
    expect(find.text('Could not load the notes'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('right-to-left notes render right-to-left', (tester) async {
    final arabic = Note.fromJson({
      'id': 'n-ar',
      'lecture_id': 'ready',
      'language': 'ar',
      'verified': true,
      'content': {
        'summary': {'text': 'ملخص المحاضرة', 'citations': []},
      },
    });
    notes.put(arabic);
    await pumpAt(tester, '/courses/c/lectures/ready');

    final text = find.text('ملخص المحاضرة');
    expect(text, findsOneWidget);
    expect(Directionality.of(tester.element(text)), TextDirection.rtl);
  });

  testWidgets('long notes scroll to the end on a small window', (tester) async {
    final long = Note.fromJson({
      'id': 'n-long',
      'lecture_id': 'ready',
      'verified': true,
      'content': {
        'sections': [
          for (var s = 1; s <= 8; s++)
            {
              'id': 's$s',
              'heading': 'Section $s',
              'bullets': [
                for (var b = 1; b <= 8; b++)
                  {
                    'id': 's${s}b$b',
                    'text': 'Point $b of section $s. ' * 6,
                    'citations': [
                      {'lecture_id': 'ready', 'slide': s * 10 + b},
                    ],
                    'verified': true,
                  },
              ],
            },
        ],
        'exam_topics': [
          {'id': 'e', 'topic': 'Last topic', 'why': '', 'citations': []},
        ],
      },
    });
    notes.put(long);
    await pumpAt(
      tester,
      '/courses/c/lectures/ready',
      size: const Size(420, 700),
    );

    await tester.scrollUntilVisible(
      find.text('Last topic'),
      500,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Last topic'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
