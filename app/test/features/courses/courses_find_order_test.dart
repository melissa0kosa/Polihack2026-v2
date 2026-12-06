import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/features/courses/data/course_order.dart';
import 'package:study_app/features/courses/data/course_term.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';

// Names as they come from Moodle.
const af = Course(
  id: 'af',
  name: 'Algoritmi Fundamentali / Fundamental Algorithms, Sem. 1, 2026-2027',
  code: 'AF (2026/2027)',
);
const oop = Course(
  id: 'oop',
  name: 'Object Oriented Programming (2026/2027 - M. Joldoș)',
);
const cp = Course(
  id: 'cp',
  name: 'Computer Programming (M.Joldoș) - fall 2025',
);
const alp = Course(
  id: 'alp',
  name: 'Assembly Language Programming, Sem. 2, 2025/2026',
);
const sec = Course(id: 'sec', name: 'Cursul 3 - Cybersecurity Seminars');

void main() {
  group('CourseTerm', () {
    test('reads the school year and semester from Moodle names', () {
      final af1 = CourseTerm.of(af)!;
      expect((af1.year, af1.semester), ('2026/2027', 1));
      final o = CourseTerm.of(oop)!;
      expect((o.year, o.semester), ('2026/2027', null));
      final c = CourseTerm.of(cp)!;
      expect((c.year, c.semester), ('2025/2026', 1));
      final a = CourseTerm.of(alp)!;
      expect((a.year, a.semester), ('2025/2026', 2));
      expect(CourseTerm.of(sec), isNull);
      expect(CourseTerm.parse('Spring 2026'), isNotNull);
      expect(CourseTerm.parse('2025/2027'), isNull, reason: 'not one year');
    });

    test('filter choices: newest year first, its semesters, then other', () {
      expect(
        [
          for (final f in termFilters([af, oop, cp, alp, sec])) f.label,
        ],
        [
          'All semesters',
          '2026/2027',
          '2026/2027 · Semester 1',
          '2025/2026',
          '2025/2026 · Semester 1',
          '2025/2026 · Semester 2',
          'No semester',
        ],
      );
      expect(const YearTerm(2026).matches(oop), isTrue);
      expect(const YearTerm(2026, 1).matches(oop), isFalse);
      expect(const OtherTerms().matches(sec), isTrue);
    });
  });

  test('saved order first, new courses after in their usual order', () {
    expect(
      [
        for (final c in inOrder([af, oop, cp, alp], ['cp', 'af'])) c.id,
      ],
      ['cp', 'af', 'oop', 'alp'],
    );
  });

  Future<void> pump(WidgetTester tester, {double width = 1200}) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = InMemoryCoursesRepository(
      courses: const [af, oop, cp, alp, sec],
    );
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [coursesRepositoryProvider.overrideWithValue(repo)],
        child: const StudyApp(initialLocation: '/courses'),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  List<String> shownNames(WidgetTester tester) {
    final names = {
      af.name: 'af',
      oop.name: 'oop',
      cp.name: 'cp',
      alp.name: 'alp',
      sec.name: 'sec',
    };
    final found = [
      for (final e in names.entries)
        if (find.text(e.key).evaluate().isNotEmpty)
          (tester.getTopLeft(find.text(e.key)).dy, e.value),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final f in found) f.$2];
  }

  testWidgets('search sits in the header, in the middle', (tester) async {
    await pump(tester);
    final search = tester.getRect(find.byType(TextField));
    final appBar = tester.getRect(find.byType(AppBar));
    expect(search.top, greaterThanOrEqualTo(appBar.top));
    expect(search.bottom, lessThanOrEqualTo(appBar.bottom));
    final middle = (appBar.left + appBar.right) / 2;
    // Centred between the title and the action, close to the middle.
    expect((search.center.dx - middle).abs(), lessThan(appBar.width * 0.2));
  });

  testWidgets('typing filters by name or code; no match offers all', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'joldo');
    await tester.pump();
    expect(shownNames(tester), unorderedEquals(['oop', 'cp']));

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('No courses match'), findsOneWidget);
    await tester.tap(find.text('Show all courses'));
    await tester.pump();
    expect(shownNames(tester), hasLength(5));
  });

  testWidgets('semester filter', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Semester'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2025/2026 · Semester 2'));
    await tester.pumpAndSettle();
    expect(shownNames(tester), ['alp']);
    // The button says what is chosen.
    expect(
      find.widgetWithText(OutlinedButton, '2025/2026 · Semester 2'),
      findsOneWidget,
    );
  });

  testWidgets('dragging a course moves it, and the order is kept', (
    tester,
  ) async {
    await pump(tester);
    final before = shownNames(tester);
    expect(before.first, 'af');
    // Drag the first course below the third.
    final handle = find.byIcon(Icons.drag_indicator).first;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveBy(const Offset(0, 260));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    final after = shownNames(tester);
    expect(after.first, isNot('af'));
    expect(after, containsAll(before));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReorderableListView)),
    );
    expect(container.read(courseOrderProvider), after);
  });

  testWidgets('no drag handles while searching', (tester) async {
    await pump(tester);
    expect(find.byIcon(Icons.drag_indicator), findsNWidgets(5));
    await tester.enterText(find.byType(TextField), 'Programming');
    await tester.pump();
    expect(find.byIcon(Icons.drag_indicator), findsNothing);
  });

  testWidgets('narrow window: search below the title, no overflow', (
    tester,
  ) async {
    await pump(tester, width: 700);
    final search = tester.getRect(find.byType(TextField));
    expect(
      search.top,
      greaterThan(tester.getRect(find.byType(AppBar)).bottom - 1),
    );
    expect(tester.takeException(), isNull);
  });
}
