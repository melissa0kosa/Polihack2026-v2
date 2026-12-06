// End-to-end tour of the app for the technical demo recording.
//
// Runs the real Windows app on the demo pack (in-memory database) and clicks
// through the main flows like a user would, checking each screen on the way.
// Captions and a visible cursor are drawn on top so the recording is easy to
// follow.
//
//   flutter test integration_test/demo_tour_test.dart -d windows --dart-define=DEMO_DATA=true
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';

final _caption = ValueNotifier<String>('');
final _cursor = ValueNotifier<Offset?>(null);
final _clicking = ValueNotifier<bool>(false);
const _overlayKey = ValueKey('tour-overlay');

/// Finds [f] inside the app, never in the caption overlay.
Finder inApp(Finder f) =>
    find.descendant(of: find.byType(StudyApp), matching: f);

late WidgetTester t;

Future<void> wait(double seconds) async {
  final end = DateTime.now().add(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  while (DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

void log(String s) {
  // ignore: avoid_print
  print('[tour ${DateTime.now().toIso8601String().substring(11, 19)}] $s');
}

Future<void> say(String text, {double hold = 0}) async {
  log('caption: $text');
  _caption.value = text;
  await wait(hold);
}

/// Waits until [f] is on screen (up to [timeout] seconds).
Future<Finder> until(Finder f, {double timeout = 15}) async {
  final end = DateTime.now().add(
    Duration(milliseconds: (timeout * 1000).round()),
  );
  while (f.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) {
      final texts = inApp(find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .whereType<String>()
          .toSet();
      log('ON SCREEN: ${texts.join(' | ')}');
      throw TestFailure('Not found on screen: $f');
    }
    await t.pump(const Duration(milliseconds: 50));
  }
  return f;
}

/// Moves the drawn cursor to [f], clicks it, then waits [after] seconds.
Future<void> click(Finder f, {double after = 0.9}) async {
  final target = (await until(f)).first;
  await t.ensureVisible(target);
  await wait(0.2);
  final to = t.getCenter(target);
  final from = _cursor.value ?? to + const Offset(-200, 120);
  const steps = 30;
  for (var i = 1; i <= steps; i++) {
    final x = Curves.easeInOut.transform(i / steps);
    _cursor.value = Offset.lerp(from, to, x);
    await t.pump(const Duration(milliseconds: 16));
  }
  _clicking.value = true;
  await wait(0.15);
  await t.tap(target, warnIfMissed: false);
  await wait(0.15);
  _clicking.value = false;
  await wait(after);
}

/// Scrolls the page down until [f] is built, then clicks it.
Future<void> clickBelow(Finder f, {double after = 1.2}) async {
  final scrollable = inApp(
    find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    ),
  ).last;
  for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
    await t.timedDrag(
      scrollable,
      const Offset(0, -150),
      const Duration(milliseconds: 300),
    );
    await wait(0.1);
  }
  await click(f, after: after);
}

Future<void> typeSlowly(Finder field, String text) async {
  await click(field, after: 0.3);
  for (var i = 1; i <= text.length; i++) {
    await t.enterText(field.first, text.substring(0, i));
    await wait(0.12);
  }
}

/// Smooth visible scroll of the first scrollable under [within].
Future<void> scroll(double dy, {Finder? within, double seconds = 2}) async {
  final s = find.descendant(
    of: within ?? inApp(find.byType(Scaffold)).last,
    matching: find.byType(Scrollable),
  );
  await t.timedDrag(
    s.first,
    Offset(0, -dy),
    Duration(milliseconds: (seconds * 1000).round()),
  );
  await wait(0.6);
}

Future<void> back() => click(inApp(find.byType(BackButton)).last, after: 0.8);

Future<void> sidebar(String label) => click(
  inApp(
    find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == label,
    ),
  ).last,
  after: 1.5,
);

/// Every quiz question of the demo pack: question text -> (correct, wrong).
Map<String, (String, String)> loadQuizAnswers() {
  final answers = <String, (String, String)>{};
  final dir = Directory('../demo/pack/lectures');
  for (final f in dir.listSync(recursive: true).whereType<File>()) {
    if (!f.path.endsWith('quiz.json')) continue;
    final json = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
    for (final q in (json['questions']! as List).cast<Map<String, Object?>>()) {
      final options = (q['options']! as List).cast<Map<String, Object?>>();
      final correct = options.firstWhere(
        (o) => o['id'] == q['correct_option_id'],
      );
      final wrong = options.firstWhere(
        (o) => o['id'] != q['correct_option_id'],
      );
      answers[q['question']! as String] = (
        correct['text']! as String,
        wrong['text']! as String,
      );
    }
  }
  return answers;
}

Future<void> answerQuestion(
  Map<String, (String, String)> answers, {
  required bool right,
}) async {
  final shown = answers.keys.firstWhere(
    (q) => inApp(find.text(q)).evaluate().isNotEmpty,
  );
  final (correct, wrong) = answers[shown]!;
  log('question: $shown -> ${right ? 'right' : 'wrong'}');
  await click(inApp(find.text(right ? correct : wrong)), after: 3);
}

class TourOverlay extends StatelessWidget {
  const TourOverlay({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Positioned.fill(child: child),
          Positioned(
            key: _overlayKey,
            left: 0,
            right: 0,
            bottom: 100,
            child: IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: _caption,
                builder: (context, text, _) => AnimatedOpacity(
                  opacity: text.isEmpty ? 0 : 1,
                  duration: const Duration(milliseconds: 250),
                  child: Center(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 900),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xE6111827),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: const [
                          BoxShadow(blurRadius: 16, color: Color(0x55000000)),
                        ],
                      ),
                      child: Text(
                        text,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          height: 1.3,
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: _cursor,
                builder: (context, pos, _) => pos == null
                    ? const SizedBox()
                    : ValueListenableBuilder(
                        valueListenable: _clicking,
                        builder: (context, down, _) =>
                            CustomPaint(painter: _CursorPainter(pos, down)),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CursorPainter extends CustomPainter {
  _CursorPainter(this.pos, this.down);
  final Offset pos;
  final bool down;

  @override
  void paint(Canvas canvas, Size size) {
    if (down) {
      canvas.drawCircle(pos, 22, Paint()..color = const Color(0x553B82F6));
    }
    final path = Path()
      ..moveTo(pos.dx, pos.dy)
      ..lineTo(pos.dx, pos.dy + 22)
      ..lineTo(pos.dx + 6, pos.dy + 17)
      ..lineTo(pos.dx + 10, pos.dy + 26)
      ..lineTo(pos.dx + 14, pos.dy + 24)
      ..lineTo(pos.dx + 10, pos.dy + 15)
      ..lineTo(pos.dx + 17, pos.dy + 15)
      ..close();
    canvas.drawPath(path, Paint()..color = Colors.black);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_CursorPainter old) => old.pos != pos || old.down != down;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('demo tour: courses, notes, citations, flashcards, quiz, plan', (
    tester,
  ) async {
    t = tester;
    final answers = loadQuizAnswers();
    expect(answers, isNotEmpty, reason: 'demo pack quiz questions');

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) {
          final db = AppDatabase(DatabaseConnection(NativeDatabase.memory()));
          ref.onDispose(db.close);
          return db;
        }),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TourOverlay(child: StudyApp(showStartScreen: true)),
      ),
    );
    // Hold on the start screen so the recorder (started by the same script) is rolling.
    await wait(3);
    await until(inApp(find.text('Today')));
    await say(
      'Sparq: lecture files in, study material out. '
      'This run is an automated end-to-end test clicking through the real Windows app.',
      hold: 5,
    );

    // 1. Courses and sources.
    await sidebar('Courses');
    await until(inApp(find.text('Linear Algebra')));
    await say(
      'Courses: lectures arrive on their own from Moodle and a synced Teams/OneDrive folder.',
      hold: 4,
    );
    await say('Search and filter courses as you type.');
    await typeSlowly(inApp(find.byType(TextField)), 'alg');
    await wait(1);
    expect(inApp(find.text('Operating Systems')), findsNothing);
    await t.enterText(inApp(find.byType(TextField)).first, '');
    await wait(0.5);

    // 2. A Romanian lecture -> English notes with checked citations.
    await click(inApp(find.text('Linear Algebra')));
    await say(
      'Each lecture is processed once into notes, flashcards and a quiz.',
      hold: 1.5,
    );
    await click(inApp(find.textContaining('Curs 9')), after: 1.5);
    await say(
      'This lecture is in Romanian; the notes come out in English, the student\'s language.',
      hold: 2.5,
    );
    await scroll(260, seconds: 2.5);
    await wait(1);
    await say(
      'Every point cites its slide, and the quote is checked against it.',
    );
    await click(inApp(find.widgetWithText(ActionChip, 'Slide 2')), after: 4);
    expect(inApp(find.text('Close')), findsOneWidget);
    await click(inApp(find.text('Close')), after: 0.8);
    await back();
    await back();

    // 3. A PDF lecture: citation opens the slide itself.
    await click(inApp(find.text('Algorithms and Data Structures')));
    await click(inApp(find.textContaining('Lecture 7')), after: 1.5);
    await say('For PDF slides the citation shows the slide itself.');
    final slideChip = inApp(
      find.byWidgetPredicate(
        (w) => w is ActionChip && (w.label as Text).data!.startsWith('Slide'),
      ),
    );
    await click(slideChip, after: 4);
    await click(inApp(find.text('Close')), after: 0.8);
    await back();
    await back();

    // 4. A recording: timestamp citations.
    await click(inApp(find.text('Operating Systems')));
    await click(inApp(find.textContaining('Deadlocks')), after: 1.5);
    await say(
      'This one was an audio recording: citations jump to the moment it was said.',
    );
    final timeChip = inApp(
      find.byWidgetPredicate(
        (w) =>
            w is ActionChip &&
            RegExp(r'^\d+:\d\d').hasMatch((w.label as Text).data ?? ''),
      ),
    );
    await click(timeChip, after: 3.5);
    await click(inApp(find.text('Close')), after: 0.8);
    await back();

    // 5. Flashcards with FSRS.
    await say(
      'Flashcards are scheduled with FSRS, the spaced-repetition algorithm behind Anki.',
    );
    await click(inApp(find.text('Review cards')), after: 1.5);
    for (final rating in ['Good', 'Again']) {
      await click(inApp(find.text('Show answer')), after: 1.8);
      await click(inApp(find.text(rating)), after: 1.2);
    }
    await back();

    // 6. Quiz: one right, one wrong.
    await say('Quiz: a right answer, then a wrong one.');
    await click(inApp(find.text('Course quiz')), after: 1.5);
    await answerQuestion(answers, right: true);
    await clickBelow(inApp(find.text('Next question')), after: 1.2);
    await say('A wrong answer explains why and links the source to re-read.');
    await answerQuestion(answers, right: false);
    await scroll(200, seconds: 1.5);
    await wait(1.5);
    await back();
    await back();

    // 7. Study plan from an exam date.
    await sidebar('Study plan');
    await say(
      'Plan a course: pick a goal and an exam date, and the planner does the rest.',
    );
    await click(
      inApp(
        find.ancestor(
          of: find.text('Linear Algebra'),
          matching: find.byType(ListTile),
        ),
      ).last,
      after: 1.5,
    );
    await click(inApp(find.text('Exam coming up')), after: 1);
    await clickBelow(inApp(find.text('Choose exam date')), after: 1.5);
    await click(inApp(find.text('OK')), after: 1.2);
    await clickBelow(inApp(find.text('Create plan')), after: 3);
    await say(
      'The plan: new lectures first, then weak topics and flashcards, then mock exams before the exam.',
      hold: 3.5,
    );
    await scroll(300, seconds: 2);
    await wait(1.5);

    // 8. Today.
    await sidebar('Today');
    await say(
      'Today shows what to study now, from every course plan.',
      hold: 4,
    );
    await say(
      'All steps passed. Everything ran offline from the local database.',
      hold: 3,
    );
    _cursor.value = null;
    _caption.value = '';
    await wait(0.5);
  });
}
