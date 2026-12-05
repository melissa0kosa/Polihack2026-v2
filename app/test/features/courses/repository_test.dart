import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/features/courses/data/demo_data.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';

Lecture lecture(String id, int index, LectureStatus status) => Lecture(
  id: id,
  courseId: 'c1',
  sourceFileId: 'f-$id',
  title: 'L$index',
  orderIndex: index,
  status: status,
  outputLanguage: 'en',
);

void main() {
  test('watchCourses sorts by name and emits changes', () async {
    final repo = InMemoryCoursesRepository(
      courses: const [
        Course(id: 'b', name: 'beta'),
        Course(id: 'a', name: 'Alpha'),
      ],
    );
    final emitted = <List<String>>[];
    final sub = repo.watchCourses().listen(
      (list) => emitted.add([for (final c in list) c.name]),
    );
    await pumpEventQueue();
    repo.upsertCourse(const Course(id: 'c', name: 'Gamma'));
    await pumpEventQueue();

    expect(emitted, [
      ['Alpha', 'beta'],
      ['Alpha', 'beta', 'Gamma'],
    ]);
    await sub.cancel();
    await repo.dispose();
  });

  test(
    'watchLectures is sorted by order_index and filtered by course',
    () async {
      final repo = InMemoryCoursesRepository(
        lectures: [
          lecture('2', 2, LectureStatus.ready),
          lecture('0', 0, LectureStatus.ready),
          Lecture(
            id: 'other',
            courseId: 'c2',
            sourceFileId: 'f',
            title: 'Other',
            orderIndex: 1,
            status: LectureStatus.ready,
            outputLanguage: 'en',
          ),
        ],
      );
      final list = await repo.watchLectures('c1').first;
      expect([for (final l in list) l.id], ['0', '2']);
      await repo.dispose();
    },
  );

  test('watchCourse emits null for an unknown course', () async {
    final repo = InMemoryCoursesRepository();
    expect(await repo.watchCourse('nope').first, isNull);
    await repo.dispose();
  });

  test('demo simulation moves lectures queued → processing → ready', () {
    fakeAsync((async) {
      final repo = InMemoryCoursesRepository(
        lectures: [
          lecture('a', 0, LectureStatus.processing),
          lecture('b', 1, LectureStatus.queued),
        ],
      );
      final timer = simulateDemoProcessing(
        repo,
        interval: const Duration(seconds: 1),
      );
      LectureStatus status(String id) =>
          repo.lectures.firstWhere((l) => l.id == id).status;

      async.elapse(const Duration(seconds: 1));
      expect(status('a'), LectureStatus.ready);
      expect(status('b'), LectureStatus.queued);

      async.elapse(const Duration(seconds: 2));
      expect(status('b'), LectureStatus.ready);
      expect(repo.lectures.first.estimatedMinutes, 45);

      async.elapse(const Duration(seconds: 1));
      expect(timer.isActive, isFalse, reason: 'stops when nothing is left');
      repo.dispose();
    });
  });
}
