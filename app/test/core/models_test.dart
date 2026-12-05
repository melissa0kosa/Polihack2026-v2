import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';

void main() {
  group('Course', () {
    test('round-trips contract JSON', () {
      final json = {
        'id': '9d1e7a40-2c3b-4e5f-8a9b-0c1d2e3f4a5b',
        'name': 'Algorithms and Data Structures',
        'code': 'ADS-101',
        'source': 'moodle',
        'folder_path': null,
        'moodle_site_url': 'https://moodle.example.edu',
        'moodle_course_id': 42,
        'color': '#3B82F6',
      };
      final course = Course.fromJson(json);
      expect(course.source, CourseSource.moodle);
      expect(course.moodleCourseId, 42);
      expect(course.toJson(), json);
    });

    test('unknown source falls back to manual', () {
      final course = Course.fromJson({'id': 'c', 'name': 'X', 'source': 'x'});
      expect(course.source, CourseSource.manual);
    });
  });

  group('Lecture', () {
    Map<String, Object?> json({Object? status = 'ready'}) => {
      'id': '4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00',
      'course_id': '9d1e7a40-2c3b-4e5f-8a9b-0c1d2e3f4a5b',
      'source_file_id': 'f',
      'title': 'Lecture 5 - Heaps and priority queues.pdf',
      'order_index': 4,
      'status': status,
      'job_id': null,
      'error_code': null,
      'source_language': 'en',
      'output_language': 'en',
      'slide_count': 30,
      'duration_sec': null,
      'estimated_minutes': 60,
      'processed_at': '2026-12-05T14:03:00.000Z',
      'suggested_title': null,
    };

    test('round-trips contract JSON', () {
      final lecture = Lecture.fromJson(json());
      expect(lecture.status, LectureStatus.ready);
      expect(lecture.orderIndex, 4);
      expect(lecture.processedAt, DateTime.utc(2026, 12, 5, 14, 3));
      expect(lecture.toJson(), json());
    });

    test('unknown or missing status is treated as pending', () {
      expect(
        Lecture.fromJson(json(status: 'exploded')).status,
        LectureStatus.pending,
      );
      expect(
        Lecture.fromJson(json(status: null)).status,
        LectureStatus.pending,
      );
    });

    test('estimated_minutes may be null before processing', () {
      final lecture = Lecture.fromJson({
        ...json(status: 'queued'),
        'estimated_minutes': null,
        'processed_at': null,
      });
      expect(lecture.estimatedMinutes, isNull);
      expect(lecture.processedAt, isNull);
    });
  });
}
