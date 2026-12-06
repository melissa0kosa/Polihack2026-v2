import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/models/chat.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/worker_client/worker_models.dart';
import 'package:study_app/features/chat/chat_feature.dart';
import 'package:study_app/features/chat/chat_screen.dart';
import 'package:study_app/features/chat/data/chat_history.dart';
import 'package:study_app/features/chat/data/chat_providers.dart';
import 'package:study_app/features/chat/data/chat_service.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/notes/data/notes_providers.dart';
import 'package:study_app/features/notes/data/slide_image_loader.dart';

Lecture lecture(String id, LectureStatus status, {String lang = 'en'}) =>
    Lecture(
      id: id,
      courseId: 'c',
      sourceFileId: 'f-$id',
      title: '$id.pdf',
      orderIndex: 0,
      status: status,
      outputLanguage: lang,
    );

/// Records requests; answers with queued replies or errors.
class FakeChatService implements ChatService {
  final replies = <Object>[];
  final requests =
      <({List<ChatTurn> messages, List<String> lectureIds, String lang})>[];
  Completer<void>? gate;

  @override
  Future<ChatReply> ask({
    required String courseId,
    required List<ChatTurn> messages,
    required List<String> lectureIds,
    required String outputLanguage,
  }) async {
    requests.add((
      messages: messages,
      lectureIds: lectureIds,
      lang: outputLanguage,
    ));
    await gate?.future;
    final next = replies.removeAt(0);
    if (next is Exception) throw next;
    return next as ChatReply;
  }
}

class NoSlides implements SlideImageLoader {
  @override
  Future<Uint8List?> load(String lectureId, int slide) async => null;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late InMemoryCoursesRepository courses;
  late InMemoryChatHistoryRepository history;
  late FakeChatService chat;

  setUp(() {
    courses = InMemoryCoursesRepository(
      courses: const [Course(id: 'c', name: 'Operating Systems')],
      lectures: [
        lecture('deadlocks', LectureStatus.ready),
        lecture('paging', LectureStatus.ready),
        lecture('busy', LectureStatus.processing),
      ],
    );
    history = InMemoryChatHistoryRepository();
    chat = FakeChatService();
  });
  tearDown(() async {
    await courses.dispose();
    await history.dispose();
  });

  Future<void> pumpAt(
    WidgetTester tester,
    String location, {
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
          chatHistoryRepositoryProvider.overrideWithValue(history),
          chatServiceProvider.overrideWithValue(chat),
          chatRandomProvider.overrideWithValue(Random(1)),
          slideImageLoaderProvider.overrideWithValue(NoSlides()),
        ],
        child: StudyApp(initialLocation: location),
      ),
    );
    await settle(tester);
  }

  Future<void> ask(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await settle(tester);
  }

  ChatReply reply(String answer, {bool grounded = true}) => ChatReply.fromJson({
    'answer': answer,
    'citations': grounded
        ? [
            {'lecture_id': 'deadlocks', 'slide': 4, 'quote': 'Four conditions'},
            {'lecture_id': 'not-synced', 'start_sec': 75.0},
          ]
        : [],
    'grounded': grounded,
  });

  testWidgets('ask, see the answer with sources, open one', (tester) async {
    chat.replies.add(reply('Four conditions [1], see also [2]. Not [3].'));
    await pumpAt(tester, '/courses/c/chat');
    expect(find.text('Ask about your lectures'), findsOneWidget);
    expect(find.text('Operating Systems'), findsOneWidget);

    await ask(tester, '  What causes deadlock?  ');
    expect(find.text('What causes deadlock?'), findsOneWidget);
    expect(chat.requests.single.lectureIds, ['deadlocks', 'paging']);
    expect(chat.requests.single.lang, 'en');
    expect(
      chat.requests.single.messages.single.content,
      'What causes deadlock?',
    );

    // [1] is a known lecture: tappable. [2] is not on this device, [3] does
    // not exist: both plain text.
    expect(find.byTooltip('Open source 1'), findsNWidgets(2));
    expect(find.byTooltip('Open source 2'), findsNothing);
    expect(find.text('1 · deadlocks.pdf · Slide 4'), findsOneWidget);
    expect(find.text('2 · 01:15'), findsOneWidget);
    expect(
      find.textContaining('see also [2]. Not [3].', findRichText: true),
      findsOneWidget,
    );

    await tester.tap(find.text('1 · deadlocks.pdf · Slide 4'));
    await settle(tester);
    expect(find.text('“Four conditions”'), findsOneWidget);
  });

  testWidgets('the answer shows and keeps what it builds on', (tester) async {
    chat.replies.add(
      ChatReply(
        answer: 'Breaking a condition prevents deadlock.',
        buildsOn: const [
          BuildsOn(
            lectureId: 'paging',
            conceptId: 'k2',
            term: 'Resource graph',
            link: 'prerequisite',
          ),
        ],
      ),
    );
    await pumpAt(tester, '/courses/c/chat');
    await ask(tester, 'How is deadlock prevented?');

    expect(find.text('Builds on'), findsOneWidget);
    expect(find.text('Resource graph · paging.pdf'), findsOneWidget);
    // Shown from the stored message: the thread is read back from history.
  });

  testWidgets('follow-up sends the history; Enter sends', (tester) async {
    chat.replies
      ..add(reply('First answer [1]'))
      ..add(reply('Second answer'));
    await pumpAt(tester, '/courses/c/chat');
    await ask(tester, 'First question');

    await tester.enterText(find.byType(TextField), 'Second question');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('Second answer', findRichText: true), findsOneWidget);
    expect(chat.requests.last.messages.map((t) => t.role), [
      ChatRole.user,
      ChatRole.assistant,
      ChatRole.user,
    ]);
    expect(chat.requests.last.messages[1].content, 'First answer [1]');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('shows progress while waiting, then the answer', (tester) async {
    chat
      ..gate = Completer<void>()
      ..replies.add(reply('Done'));
    await pumpAt(tester, '/courses/c/chat');
    await ask(tester, 'Slow question');
    expect(find.text('Looking through your lectures…'), findsOneWidget);
    final send = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.send),
    );
    expect(send.onPressed, isNull);
    chat.gate!.complete();
    await settle(tester);
    expect(find.text('Looking through your lectures…'), findsNothing);
    expect(find.text('Done', findRichText: true), findsOneWidget);
  });

  testWidgets('not covered answers are labelled', (tester) async {
    chat.replies.add(
      reply('Your lectures do not cover this.', grounded: false),
    );
    await pumpAt(tester, '/courses/c/chat');
    await ask(tester, 'Weather tomorrow?');
    expect(find.text('Not covered in your lectures'), findsOneWidget);
  });

  testWidgets('errors explain and retry resends the same question', (
    tester,
  ) async {
    chat.replies
      ..add(const WorkerException('network_error', 'offline'))
      ..add(const WorkerException('not_ready', 'not indexed'))
      ..add(reply('Finally'));
    await pumpAt(tester, '/courses/c/chat');
    await ask(tester, 'Question');
    expect(
      find.text('No connection. Chat needs the internet.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(
      find.textContaining('processed before chat existed'),
      findsOneWidget,
    );

    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(find.text('Finally', findRichText: true), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(chat.requests.map((r) => r.messages.length), [1, 1, 1]);
    expect(find.text('Question'), findsOneWidget, reason: 'stored once');
  });

  testWidgets('quota_exceeded says when to try again', (tester) async {
    final soon = DateTime.now().add(const Duration(minutes: 2));
    chat.replies.add(
      WorkerException('quota_exceeded', 'limit', retryAt: soon.toUtc()),
    );
    await pumpAt(tester, '/courses/c/chat');
    await ask(tester, 'Question');
    // "at" today, or "tomorrow at" if the test runs just before midnight.
    expect(
      find.textContaining(
        RegExp(r'limit is reached for now\. Try again .*at '),
      ),
      findsOneWidget,
    );
  });

  testWidgets('an answer can be copied', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    chat.replies.add(reply('Four conditions [1]'));
    await pumpAt(tester, '/courses/c/chat');
    await ask(tester, 'Question');
    expect(
      find.byTooltip('Copy answer'),
      findsOneWidget,
      reason: 'answers only',
    );

    await tester.tap(find.byTooltip('Copy answer'));
    await settle(tester);
    expect(copied, 'Four conditions [1]');
    expect(find.text('Answer copied'), findsOneWidget);
  });

  testWidgets('the input keeps focus after sending', (tester) async {
    chat.replies
      ..add(reply('One'))
      ..add(reply('Two'));
    await pumpAt(tester, '/courses/c/chat');
    await tester.tap(find.text('Summarize the main ideas'));
    await settle(tester);
    EditableText input() => tester.widget<EditableText>(
      find.descendant(
        of: find.byType(TextField),
        matching: find.byType(EditableText),
      ),
    );
    expect(input().focusNode.hasFocus, isTrue, reason: 'after a suggestion');

    await ask(tester, 'Second');
    expect(input().focusNode.hasFocus, isTrue, reason: 'after Send');
  });

  group('chatRetryTime', () {
    final now = DateTime(2026, 12, 5, 14);
    String hm(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
    String? of(DateTime? at) => chatRetryTime(at, now: now, formatTime: hm);

    test('today, tomorrow, or nothing', () {
      expect(of(DateTime(2026, 12, 5, 16)), 'at 16:00');
      expect(of(DateTime(2026, 12, 6, 8, 30)), 'tomorrow at 8:30');
      expect(of(DateTime(2026, 12, 8, 8)), isNull, reason: 'days away');
      expect(of(DateTime(2026, 12, 5, 13)), isNull, reason: 'already past');
      expect(of(null), isNull);
    });

    test('a UTC retry_at is shown in local time', () {
      final at = DateTime(2026, 12, 5, 16);
      expect(of(at.toUtc()), 'at 16:00');
    });

    test('message falls back without a time', () {
      expect(
        chatErrorMessage('quota_exceeded', retryTime: 'at 16:00'),
        'The AI limit is reached for now. Try again at 16:00.',
      );
      expect(
        chatErrorMessage('quota_exceeded'),
        'The AI limit is reached for now. Try again later.',
      );
    });
  });

  testWidgets('a lecture chat asks only that lecture, in its language', (
    tester,
  ) async {
    await courses.dispose();
    courses = InMemoryCoursesRepository(
      courses: const [Course(id: 'c', name: 'Operating Systems')],
      lectures: [
        lecture('deadlocks', LectureStatus.ready),
        lecture('arabic', LectureStatus.ready, lang: 'ar'),
      ],
    );
    chat.replies.add(reply('جواب'));
    await pumpAt(tester, '/courses/c/chat?lecture=arabic');
    expect(find.text('Ask this lecture'), findsOneWidget);
    expect(find.text('arabic.pdf'), findsOneWidget);
    await ask(tester, 'Question');
    expect(chat.requests.single.lectureIds, ['arabic']);
    expect(chat.requests.single.lang, 'ar');
    final answer = find.text('جواب', findRichText: true);
    expect(Directionality.of(tester.element(answer)), TextDirection.rtl);
  });

  testWidgets('no ready lectures: nothing to ask, input disabled', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/c/chat?lecture=busy');
    expect(find.text('Nothing to ask yet'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
  });

  testWidgets('clear asks first and empties the thread', (tester) async {
    chat.replies.add(reply('Answer'));
    await pumpAt(tester, '/courses/c/chat');
    await ask(tester, 'Question');
    await tester.tap(find.byTooltip('Clear chat'));
    await settle(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.text('Question'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear chat'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
    await settle(tester);
    expect(find.text('Ask about your lectures'), findsOneWidget);
  });

  testWidgets('suggestions ask right away', (tester) async {
    chat.replies.add(reply('Summary'));
    await pumpAt(tester, '/courses/c/chat');
    await tester.tap(find.text('Summarize the main ideas'));
    await settle(tester);
    expect(
      chat.requests.single.messages.single.content,
      'Summarize the main ideas',
    );
  });

  // On by default (#144); hidden in builds with --dart-define=CHAT=false.
  testWidgets('Ask about this course on the course page', (tester) async {
    await pumpAt(tester, '/courses/c');
    await tester.tap(find.text('Ask about this course'));
    await settle(tester);
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(
      tester.widget<ChatScreen>(find.byType(ChatScreen)).lectureId,
      isNull,
    );
  }, skip: !chatEnabled);

  // Every course offers the chat, also before a lecture is ready (#257).
  testWidgets('course page offers Ask before any lecture is ready', (
    tester,
  ) async {
    await courses.dispose();
    courses = InMemoryCoursesRepository(
      courses: const [Course(id: 'c', name: 'Operating Systems')],
      lectures: [lecture('busy', LectureStatus.processing)],
    );
    await pumpAt(tester, '/courses/c');
    await tester.tap(find.text('Ask about this course'));
    await settle(tester);
    expect(find.text('Nothing to ask yet'), findsOneWidget);
  }, skip: !chatEnabled);

  testWidgets('each course in the list has a chat button', (tester) async {
    await pumpAt(tester, '/courses');
    await tester.tap(find.byTooltip('Ask about Operating Systems'));
    await settle(tester);
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).courseId, 'c');

    // Back returns to the list.
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    // Let the page transition back finish.
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ChatScreen).hitTestable(), findsNothing);
    expect(find.text('Operating Systems').hitTestable(), findsOneWidget);
  }, skip: !chatEnabled);

  testWidgets('small window has no overflow', (tester) async {
    chat.replies.add(reply('A long answer [1]. ' * 30));
    await pumpAt(tester, '/courses/c/chat', size: const Size(360, 640));
    expect(tester.takeException(), isNull);
    await ask(tester, 'A long question ' * 20);
    expect(tester.takeException(), isNull);
  });
}
