import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/models/course.dart';
import '../../../core/onboarding/course_finder.dart';
import '../../../core/onboarding/subject_matcher.dart';
import '../../../core/watcher/processing_selection.dart';
import '../../courses/data/courses_providers.dart';
import '../../sources/data/sources_providers.dart';
import '../../demo/data/demo_pack_providers.dart';
import 'course_setup.dart';

/// Finds and starts courses. In demo mode it matches the demo courses (the
/// demo pack's, #121) and starts nothing.
final courseSetupProvider = Provider<CourseSetup>((ref) {
  if (ref.watch(demoPackProvider) != null ||
      AppConfig.fromEnvironment().demoData) {
    return AppCourseSetup(
      finder: (subject) async {
        final repo = ref.read(coursesRepositoryProvider);
        final courses = await repo.watchCourses().first;
        return matchSubject(subject, [
          for (final c in courses)
            MatchCandidate(
              source: c.source == CourseSource.moodle
                  ? MatchSource.moodle
                  : MatchSource.folder,
              courseId: c.id,
              name: c.name,
              code: c.code,
              lectureCount: (await repo.watchLectures(c.id).first).length,
            ),
        ]);
      },
      folders: ref.watch(watchedFoldersServiceProvider),
      processMoodleCourse: (_) async {},
    );
  }
  return AppCourseSetup(
    finder: (subject) => ref.read(courseFinderProvider).find(subject),
    folders: ref.watch(watchedFoldersServiceProvider),
    // Moodle courses are processed only once chosen (#90).
    processMoodleCourse: (id) =>
        ref.read(processingSelectionProvider).setChosen(id, chosen: true),
  );
});
