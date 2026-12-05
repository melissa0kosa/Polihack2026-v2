import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/db/study_preferences_repository.dart';
import 'package:study_app/core/planner/planner.dart';

/// Triage and "Plan it anyway" through the repository (contracts §2.11, v10, issue #264).
void main() {
  late AppDatabase db;
  late StudyPlanRepository repo;
  final monday = CalendarDate(2026, 12, 7);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    DateTime clock() => DateTime(2026, 12, 7, 9);
    repo = StudyPlanRepository(
      db,
      clock: clock,
      random: Random(1),
      preferences: StudyPreferencesRepository(db, clock: clock),
    );
    await db
        .into(db.courses)
        .insert(
          CoursesCompanion.insert(id: 'c', name: 'Algebra', source: 'manual'),
        );
    for (var i = 0; i < 8; i++) {
      await db
          .into(db.lectures)
          .insert(
            LecturesCompanion.insert(
              id: 'l$i',
              courseId: 'c',
              sourceFileId: 's$i',
              title: 'Lecture $i',
              orderIndex: Value(i),
              outputLanguage: 'en',
              estimatedMinutes: const Value(90),
            ),
          );
      // Even lectures have exam topics in their note, odd ones none. l7 has no note yet.
      if (i == 7) continue;
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              id: 'n$i',
              lectureId: 'l$i',
              language: 'en',
              content: jsonEncode({
                'summary': 'S',
                'exam_topics': [
                  if (i.isEven)
                    {'id': 't', 'topic': 'T', 'why': 'W', 'citations': []},
                ],
              }),
              model: 'm',
              generatedAt: DateTime(2026, 12, 1),
            ),
          );
    }
  });
  tearDown(() => db.close());

  Future<StudyPlanView> plan() async =>
      (await repo.watchPlan('c', anyGoal: true).first)!;

  Set<Object?> droppedIds(StudyPlanView p) => {
    for (final a in p.adjustments)
      if (a.code == 'dropped') a.fields['lecture_id'],
  };

  Future<void> tightExam() => repo.savePlan(
    courseId: 'c',
    examDate: monday.addDays(4),
    hoursPerDay: const WeeklyHours.everyDay(1),
  );

  test('a tight exam drops lectures without exam topics, low_yield', () async {
    await tightExam();
    final p = await plan();
    final dropped = [
      for (final a in p.adjustments)
        if (a.code == 'dropped') a,
    ];
    expect(dropped, isNotEmpty);
    for (final d in dropped) {
      expect(d.fields['reason'], 'low_yield');
      expect({'l1', 'l3', 'l5'}, contains(d.fields['lecture_id']));
    }
    // No tasks for a dropped lecture.
    expect(p.tasks.where((t) => droppedIds(p).contains(t.lectureId)), isEmpty);
  });

  test(
    'a pinned lecture is planned anyway; unpinning lets triage drop it',
    () async {
      await tightExam();
      final first = droppedIds(await plan()).first! as String;
      await repo.pinLecture('c', first);
      var p = await plan();
      expect(droppedIds(p), isNot(contains(first)));
      expect(p.tasks.where((t) => t.lectureId == first), isNotEmpty);
      await repo.unpinLecture('c', first);
      p = await plan();
      expect(droppedIds(p), contains(first));
    },
  );

  test('a roomy exam drops nothing', () async {
    await repo.savePlan(
      courseId: 'c',
      examDate: monday.addDays(40),
      hoursPerDay: const WeeklyHours.everyDay(3),
    );
    expect(droppedIds(await plan()), isEmpty);
  });
}
