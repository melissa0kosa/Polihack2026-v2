import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/db/database.dart';
import '../../../core/db/repositories/drift_courses_repository.dart';
import '../../../core/models/course.dart';
import '../../../core/models/lecture.dart';
import '../../demo/data/demo_pack_providers.dart';
import 'courses_repository.dart';
import 'demo_data.dart';

/// The data source for courses and lectures: the local database (#13). With
/// `--dart-define=DEMO_DATA=true` the demo pack is loaded into it (#121), or
/// the built-in samples are shown when there is no pack.
final coursesRepositoryProvider = Provider<CoursesRepository>((ref) {
  if (usesDemoPack(ref) || !AppConfig.fromEnvironment().demoData) {
    return DriftCoursesRepository(ref.watch(appDatabaseProvider));
  }
  final repository = demoCoursesRepository();
  final simulation = simulateDemoProcessing(repository);
  ref.onDispose(() {
    simulation.cancel();
    repository.dispose();
  });
  return repository;
});

final coursesProvider = StreamProvider<List<Course>>(
  (ref) => ref.watch(coursesRepositoryProvider).watchCourses(),
);

final courseProvider = StreamProvider.family<Course?, String>(
  (ref, courseId) => ref.watch(coursesRepositoryProvider).watchCourse(courseId),
);

final lecturesProvider = StreamProvider.family<List<Lecture>, String>(
  (ref, courseId) =>
      ref.watch(coursesRepositoryProvider).watchLectures(courseId),
);

/// One lecture of a course, or null when it does not exist.
final lectureProvider =
    StreamProvider.family<Lecture?, ({String courseId, String lectureId})>(
      (ref, ids) => ref
          .watch(coursesRepositoryProvider)
          .watchLectures(ids.courseId)
          .map(
            (lectures) =>
                lectures.where((l) => l.id == ids.lectureId).firstOrNull,
          ),
    );
