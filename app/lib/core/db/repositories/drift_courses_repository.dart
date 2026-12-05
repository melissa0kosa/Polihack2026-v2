import 'package:drift/drift.dart';

import '../../../features/courses/data/courses_repository.dart';
import '../../models/course.dart';
import '../../models/enum_parsing.dart';
import '../../models/lecture.dart';
import '../database.dart';

/// [CoursesRepository] on the local database. Soft-deleted rows are hidden.
class DriftCoursesRepository implements CoursesRepository {
  DriftCoursesRepository(this._db);

  final AppDatabase _db;

  @override
  bool get isDemo => false;

  @override
  Stream<List<Course>> watchCourses() {
    final query = _db.select(_db.courses)
      ..where((c) => c.deletedAt.isNull())
      ..orderBy([
        (c) => OrderingTerm(expression: c.name.collate(Collate.noCase)),
      ]);
    return query.watch().map((rows) => rows.map(courseFromRow).toList());
  }

  @override
  Stream<Course?> watchCourse(String courseId) {
    final query = _db.select(_db.courses)
      ..where((c) => c.id.equals(courseId) & c.deletedAt.isNull());
    return query.watchSingleOrNull().map(
      (row) => row == null ? null : courseFromRow(row),
    );
  }

  @override
  Stream<List<Lecture>> watchLectures(String courseId) {
    final query = _db.select(_db.lectures)
      ..where((l) => l.courseId.equals(courseId) & l.deletedAt.isNull())
      ..orderBy([
        (l) => OrderingTerm(expression: l.orderIndex),
        (l) => OrderingTerm(expression: l.title),
      ]);
    return query.watch().map((rows) => rows.map(lectureFromRow).toList());
  }
}

Course courseFromRow(CourseRow row) => Course(
  id: row.id,
  name: row.name,
  code: row.code,
  source: parseEnum(CourseSource.values, row.source, CourseSource.manual),
  folderPath: row.folderPath,
  moodleSiteUrl: row.moodleSiteUrl,
  moodleCourseId: row.moodleCourseId,
  color: row.color,
);

Lecture lectureFromRow(LectureRow row) => Lecture(
  id: row.id,
  courseId: row.courseId,
  sourceFileId: row.sourceFileId,
  title: row.title,
  orderIndex: row.orderIndex,
  // Unknown status: treat as not uploaded yet, the safest default (contracts §1).
  status: parseEnum(LectureStatus.values, row.status, LectureStatus.pending),
  outputLanguage: row.outputLanguage,
  jobId: row.jobId,
  errorCode: row.errorCode,
  sourceLanguage: row.sourceLanguage,
  slideCount: row.slideCount,
  durationSec: row.durationSec,
  estimatedMinutes: row.estimatedMinutes,
  processedAt: row.processedAt?.toUtc(),
  suggestedTitle: row.suggestedTitle,
);
