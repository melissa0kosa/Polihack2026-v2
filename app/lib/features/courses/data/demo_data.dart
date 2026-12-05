import 'dart:async';

import '../../../core/models/course.dart';
import '../../../core/models/lecture.dart';
import 'in_memory_courses_repository.dart';

/// Demo courses shown until the local database (#13) is connected.
InMemoryCoursesRepository demoCoursesRepository() {
  Lecture lecture(
    String course,
    int index,
    String title,
    LectureStatus status, {
    int? minutes,
    String? errorCode,
  }) => Lecture(
    id: 'demo-$course-$index',
    courseId: 'demo-$course',
    sourceFileId: 'demo-file-$course-$index',
    title: title,
    orderIndex: index,
    status: status,
    outputLanguage: 'en',
    estimatedMinutes: minutes,
    errorCode: errorCode,
  );

  return InMemoryCoursesRepository(
    isDemo: true,
    courses: const [
      Course(
        id: 'demo-ads',
        name: 'Algorithms and Data Structures',
        code: 'ADS-101',
        source: CourseSource.folder,
        color: '#3B82F6',
      ),
      Course(
        id: 'demo-la',
        name: 'Linear Algebra',
        code: 'MATH-120',
        source: CourseSource.moodle,
        color: '#10B981',
      ),
      Course(
        id: 'demo-os',
        name: 'Operating Systems',
        source: CourseSource.manual,
      ),
    ],
    lectures: [
      lecture(
        'ads',
        0,
        'Lecture 1 - Complexity.pdf',
        LectureStatus.ready,
        minutes: 38,
      ),
      lecture(
        'ads',
        1,
        'Lecture 2 - Sorting.pptx',
        LectureStatus.ready,
        minutes: 52,
      ),
      lecture(
        'ads',
        2,
        'Lecture 3 - Heaps and priority queues.pdf',
        LectureStatus.processing,
      ),
      lecture(
        'ads',
        3,
        'Lecture 4 - Graphs (recording).mp3',
        LectureStatus.queued,
      ),
      lecture(
        'ads',
        4,
        'Lecture 5 - Shortest paths.pdf',
        LectureStatus.pending,
      ),
      lecture(
        'la',
        0,
        'Vectors and matrices.pdf',
        LectureStatus.ready,
        minutes: 30,
      ),
      lecture(
        'la',
        1,
        'Determinants (scanned).pdf',
        LectureStatus.failed,
        errorCode: 'extraction_failed',
      ),
    ],
  );
}

/// Moves demo lectures forward one step every [interval]
/// (queued → processing → ready), so live status updates are visible.
Timer simulateDemoProcessing(
  InMemoryCoursesRepository repository, {
  Duration interval = const Duration(seconds: 6),
}) {
  return Timer.periodic(interval, (timer) {
    final active =
        repository.lectures
            .where(
              (l) =>
                  l.status == LectureStatus.queued ||
                  l.status == LectureStatus.processing,
            )
            .toList()
          ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    if (active.isEmpty) {
      timer.cancel();
      return;
    }
    final next = active.first;
    repository.upsertLecture(
      next.status == LectureStatus.processing
          ? next.copyWith(
              status: LectureStatus.ready,
              estimatedMinutes: 45,
              processedAt: DateTime.now().toUtc(),
            )
          : next.copyWith(status: LectureStatus.processing),
    );
  });
}
