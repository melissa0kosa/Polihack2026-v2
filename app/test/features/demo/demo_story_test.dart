import 'dart:math';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/features/demo/data/demo_pack.dart';
import 'package:study_app/features/courses/widgets/cloud_file_marker.dart';
import 'package:study_app/features/demo/data/demo_pack_providers.dart';
import 'package:study_app/features/study_plan/data/study_plan_providers.dart';

final now = DateTime(2026, 12, 7, 10);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Lets database work started from the UI finish.
Future<void> drain(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late AppDatabase db;
  late DemoPack pack;

  setUp(() {
    db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    pack = DemoPack.read(DemoPack.locate()!);
  });
  tearDown(() => db.close());

  Future<void> pumpAt(WidgetTester tester, String location) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          demoPackProvider.overrideWithValue(pack),
          appDatabaseProvider.overrideWithValue(db),
          studyPlanRepositoryProvider.overrideWithValue(
            StudyPlanRepository(db, clock: () => now, random: Random(1)),
          ),
          planClockProvider.overrideWithValue(() => now),
        ],
        child: StudyApp(initialLocation: location),
      ),
    );
    await drain(tester);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    final finder = find.text(text).last;
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle(tester);
  }

  testWidgets('Courses show the pack, without the sample-data chip', (
    tester,
  ) async {
    await pumpAt(tester, '/courses');
    expect(find.text('Linear Algebra'), findsOneWidget);
    expect(find.text('Algorithms and Data Structures'), findsOneWidget);
    expect(find.text('Operating Systems'), findsOneWidget);
    expect(find.text('Demo data'), findsNothing);
  });

  testWidgets('no cloud marker on pack lectures: they have no files (#296)', (
    tester,
  ) async {
    final la = pack.courses[1].id;
    final curs9 = pack.lectures
        .singleWhere((l) => l.lecture.courseId == la)
        .lecture;
    await pumpAt(tester, '/courses/$la');
    expect(find.text(curs9.title), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(CloudFileMarker),
        matching: find.byType(Icon),
      ),
      findsNothing,
    );
  });

  testWidgets('no Open file on a pack lecture (#296)', (tester) async {
    final la = pack.courses[1].id;
    final curs9 = pack.lectures
        .singleWhere((l) => l.lecture.courseId == la)
        .lecture;
    await pumpAt(tester, '/courses/$la/lectures/${curs9.id}');
    expect(find.text('Summary'), findsOneWidget);
    expect(find.text('Open file'), findsNothing);
    expect(find.byIcon(Icons.open_in_new), findsNothing);
  });

  testWidgets('0:15 → 2:20: Linear Algebra, exam goal, plan from the pack', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/start');
    // Results appear while typing; each has its own Add button.
    await tester.enterText(find.byType(TextField), 'Linear Algebra');
    await drain(tester);
    expect(find.text('Moodle · MATH-120 · 1 lecture'), findsOneWidget);

    await tapText(tester, 'Add');
    expect(find.text('Linear Algebra added to your courses'), findsOneWidget);
    expect(find.text('Exam coming up'), findsOneWidget);

    await tapText(tester, 'Choose exam date');
    await tester.tap(find.text('21'));
    await tester.tap(find.text('OK'));
    await settle(tester);
    await tapText(tester, 'Create plan');
    await drain(tester);
    expect(find.text('The lecture is processed'), findsOneWidget);

    await tapText(tester, 'Open my plan');
    await drain(tester);
    expect(find.text('Exam Mon 21 Dec · in 14 days'), findsOneWidget);
    // Today's first task is learning the pack's Romanian lecture.
    final curs9 = pack.lectures
        .singleWhere((l) => l.lecture.courseId == pack.courses[1].id)
        .lecture
        .title;
    expect(find.text('Learn $curs9'), findsWidgets);
  });
}
