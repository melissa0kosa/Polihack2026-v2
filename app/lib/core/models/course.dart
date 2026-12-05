import 'enum_parsing.dart';

/// Where a course comes from (contracts §2.1).
enum CourseSource { folder, moodle, manual }

/// A course (contracts §2.1). Sync columns are handled by the data layer.
class Course {
  const Course({
    required this.id,
    required this.name,
    this.code,
    this.source = CourseSource.manual,
    this.folderPath,
    this.moodleSiteUrl,
    this.moodleCourseId,
    this.color,
  });

  factory Course.fromJson(Map<String, Object?> json) => Course(
    id: json['id']! as String,
    name: json['name']! as String,
    code: json['code'] as String?,
    source: parseEnum(CourseSource.values, json['source'], CourseSource.manual),
    folderPath: json['folder_path'] as String?,
    moodleSiteUrl: json['moodle_site_url'] as String?,
    moodleCourseId: (json['moodle_course_id'] as num?)?.toInt(),
    color: json['color'] as String?,
  );

  final String id;
  final String name;
  final String? code;
  final CourseSource source;

  /// Local only, never synced.
  final String? folderPath;
  final String? moodleSiteUrl;
  final int? moodleCourseId;

  /// Hex colour, e.g. `#3B82F6`.
  final String? color;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'code': code,
    'source': source.name,
    'folder_path': folderPath,
    'moodle_site_url': moodleSiteUrl,
    'moodle_course_id': moodleCourseId,
    'color': color,
  };
}
