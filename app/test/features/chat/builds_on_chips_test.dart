import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/models/chat.dart';
import 'package:study_app/features/chat/widgets/message_bubble.dart';

const heaps = 'lecture-heaps';
const sorting = 'lecture-sorting';

ChatMessage answer(List<BuildsOn> buildsOn) => ChatMessage(
  id: 'm1',
  courseId: 'course-1',
  role: ChatRole.assistant,
  content: 'build_heap sifts down every non-leaf.',
  createdAt: DateTime.utc(2026, 12, 6),
  buildsOn: buildsOn,
);

const siftDown = BuildsOn(
  lectureId: heaps,
  conceptId: 'k6',
  term: 'Sift down',
  link: 'prerequisite',
);

void main() {
  late String? opened;

  Future<void> pump(WidgetTester tester, ChatMessage message) async {
    opened = null;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: MessageBubble(
              message: message,
              lectureTitles: const {heaps: 'Heaps', sorting: 'Sorting'},
            ),
          ),
        ),
        GoRoute(
          path: '/courses/:courseId/lectures/:lectureId',
          builder: (context, state) {
            opened =
                '${state.pathParameters['courseId']}/'
                '${state.pathParameters['lectureId']}';
            return const Scaffold(body: Text('notes'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
  }

  testWidgets('shows what the answer builds on and opens its lecture', (
    tester,
  ) async {
    await pump(tester, answer([siftDown]));

    expect(find.text('Builds on'), findsOneWidget);
    expect(find.text('Sift down · Heaps'), findsOneWidget);

    await tester.tap(find.text('Sift down · Heaps'));
    await tester.pumpAndSettle();
    expect(opened, 'course-1/$heaps');
  });

  testWidgets('nothing when empty or only unknown lectures', (tester) async {
    await pump(tester, answer(const []));
    expect(find.text('Builds on'), findsNothing);

    await pump(
      tester,
      answer(const [
        BuildsOn(
          lectureId: 'deleted-lecture',
          conceptId: 'k1',
          term: 'Gone',
          link: 'same_as',
        ),
      ]),
    );
    expect(find.text('Builds on'), findsNothing);
    expect(find.textContaining('Gone'), findsNothing);
  });

  testWidgets('a long term does not overflow a small window', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await pump(
      tester,
      answer([
        BuildsOn(
          lectureId: sorting,
          conceptId: 'k1',
          term: 'A very long concept name ' * 6,
          link: 'part_of',
        ),
      ]),
    );
    expect(tester.takeException(), isNull);
  });
}
