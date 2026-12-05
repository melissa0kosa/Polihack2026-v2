import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import 'database.dart';

/// Namespace of a course's first-source id (contracts §2.13). Must match
/// `public.course_first_source_id` in supabase/migrations.
const firstSourceNamespace = '6f0b3d2a-6c64-4b8e-9a51-0c6e1d4b7f10';

/// The fixed id of [courseId]'s first source: uuid v5 of the course id (lowercase text) in
/// [firstSourceNamespace]. The server's backfill and every device use the same id, so two
/// devices never create two sources for one course (#140).
String firstSourceId(String courseId) =>
    uuidV5(firstSourceNamespace, courseId.toLowerCase());

/// RFC 4122 name-based uuid, version 5 (SHA-1).
String uuidV5(String namespace, String name) {
  final ns = namespace.replaceAll('-', '');
  final bytes = <int>[
    for (var i = 0; i < 32; i += 2)
      int.parse(ns.substring(i, i + 2), radix: 16),
    ...utf8.encode(name),
  ];
  final hash = sha1.convert(bytes).bytes.sublist(0, 16);
  hash[6] = (hash[6] & 0x0f) | 0x50;
  hash[8] = (hash[8] & 0x3f) | 0x80;
  final hex = [for (final b in hash) b.toRadixString(16).padLeft(2, '0')]
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// What removing a source takes away, for the confirmation ("3 lectures and 41 cards").
class SourceRemoval {
  const SourceRemoval({required this.lectures, required this.cards});

  /// Lectures left without any live source file.
  final int lectures;

  /// Their live flashcards (their review history stays in the database, §1).
  final int cards;
}

/// Course sources on this device (contracts §2.13).
class CourseSourcesRepository {
  CourseSourcesRepository._();

  /// The counts [removeSource] would remove; changes nothing.
  static Future<SourceRemoval> previewRemove(
    AppDatabase db,
    String sourceId,
  ) async {
    final plan = await _removalPlan(db, sourceId);
    return plan?.counts ?? const SourceRemoval(lectures: 0, cards: 0);
  }

  /// **Remove from course** (§2.13): soft-deletes the source and its source files, and the
  /// lectures left without a live source file, in one write that syncs to every device.
  /// A removed Moodle source stays as a deleted row, so Moodle sync does not import that
  /// Moodle course again. Stopping a folder's watcher is up to the caller
  /// (`SourceRemover`). Returns what was removed.
  static Future<SourceRemoval> removeSource(
    AppDatabase db,
    String sourceId, {
    DateTime? now,
  }) => db.transaction(() async {
    final plan = await _removalPlan(db, sourceId);
    if (plan == null) return const SourceRemoval(lectures: 0, cards: 0);
    final stamp = now ?? DateTime.now().toUtc();
    final gone = CourseSourcesCompanion(
      deletedAt: Value(stamp),
      updatedAt: Value(stamp),
      dirty: const Value(true),
    );
    await (db.update(
      db.courseSources,
    )..where((s) => s.id.equals(sourceId))).write(gone);
    await (db.update(
      db.sourceFiles,
    )..where((f) => f.id.isIn(plan.files))).write(
      SourceFilesCompanion(
        deletedAt: Value(stamp),
        updatedAt: Value(stamp),
        dirty: const Value(true),
      ),
    );
    await (db.update(
      db.lectures,
    )..where((l) => l.id.isIn(plan.lectures))).write(
      LecturesCompanion(
        deletedAt: Value(stamp),
        updatedAt: Value(stamp),
        dirty: const Value(true),
      ),
    );
    return plan.counts;
  });

  static Future<
    ({List<String> files, List<String> lectures, SourceRemoval counts})?
  >
  _removalPlan(AppDatabase db, String sourceId) async {
    final source =
        await (db.select(db.courseSources)
              ..where((s) => s.id.equals(sourceId) & s.deletedAt.isNull()))
            .getSingleOrNull();
    if (source == null) return null;
    // Files made before contract v6 have no course_source_id: they belong to this source when
    // it is the course's only live source of their origin.
    final sameKind =
        await (db.select(db.courseSources)..where(
              (s) =>
                  s.courseId.equals(source.courseId) &
                  s.kind.equals(source.kind) &
                  s.deletedAt.isNull(),
            ))
            .get();
    final unlinkedToo = sameKind.length == 1;
    final live =
        await (db.select(db.sourceFiles)..where(
              (f) => f.courseId.equals(source.courseId) & f.deletedAt.isNull(),
            ))
            .get();
    bool ofSource(SourceFileRow f) =>
        f.courseSourceId == source.id ||
        (unlinkedToo && f.courseSourceId == null && f.origin == source.kind);
    final files = [
      for (final f in live)
        if (ofSource(f)) f,
    ];
    final kept = {
      for (final f in live)
        if (!ofSource(f) && f.lectureId != null) f.lectureId!,
    };
    final candidates = {
      for (final f in files)
        if (f.lectureId != null && !kept.contains(f.lectureId)) f.lectureId!,
    };
    final lectures =
        await (db.selectOnly(db.lectures)
              ..addColumns([db.lectures.id])
              ..where(
                db.lectures.id.isIn(candidates) &
                    db.lectures.deletedAt.isNull(),
              ))
            .map((r) => r.read(db.lectures.id)!)
            .get();
    final cardCount = db.flashcards.id.count();
    final cards =
        await (db.selectOnly(db.flashcards)
              ..addColumns([cardCount])
              ..where(
                db.flashcards.lectureId.isIn(lectures) &
                    db.flashcards.deletedAt.isNull(),
              ))
            .map((r) => r.read(cardCount) ?? 0)
            .getSingle();
    return (
      files: [for (final f in files) f.id],
      lectures: lectures,
      counts: SourceRemoval(lectures: lectures.length, cards: cards),
    );
  }

  /// Sets `course_source_id` on live source files that have none yet (found by the folder
  /// watcher or Moodle sync since contract v6), when their course has exactly one live source
  /// of that origin and that source is **on the server** (pulled or pushed): older servers
  /// without the column then never receive it. Runs before each push of `source_files`.
  static Future<void> linkFiles(AppDatabase db, {DateTime? now}) =>
      db.transaction(() async {
        final sources =
            await (db.select(db.courseSources)..where(
                  (s) => s.deletedAt.isNull() & s.serverUpdatedAt.isNotNull(),
                ))
                .get();
        final byCourseKind = <String, List<CourseSourceRow>>{};
        for (final s in sources) {
          (byCourseKind['${s.courseId}|${s.kind}'] ??= []).add(s);
        }
        final stamp = now ?? DateTime.now().toUtc();
        for (final entry in byCourseKind.values) {
          // Several folders or Moodle courses in one course: which one a file came from is
          // not known here; those files keep null (merge_courses sets it on the server).
          if (entry.length != 1) continue;
          final source = entry.single;
          await (db.update(db.sourceFiles)..where(
                (f) =>
                    f.courseId.equals(source.courseId) &
                    f.origin.equals(source.kind) &
                    f.courseSourceId.isNull() &
                    f.deletedAt.isNull(),
              ))
              .write(
                SourceFilesCompanion(
                  courseSourceId: Value(source.id),
                  updatedAt: Value(stamp),
                  dirty: const Value(true),
                ),
              );
        }
      });

  /// Gives every live folder or Moodle course its first source when it has none yet: courses
  /// made by builds before contract v6, here or on another device. Runs before each push of
  /// `course_sources`, after the pull, so a source the server already has is never written
  /// twice (same fixed id). Also fills in this device's folder of a pulled folder source.
  static Future<void> ensureFirstSources(AppDatabase db) => db.transaction(
    () async {
      final courses =
          await (db.select(db.courses)..where(
                (c) =>
                    c.deletedAt.isNull() &
                    c.source.isIn(const ['folder', 'moodle']),
              ))
              .get();
      for (final course in courses) {
        final id = firstSourceId(course.id);
        final existing = await (db.select(
          db.courseSources,
        )..where((s) => s.id.equals(id))).getSingleOrNull();

        if (existing != null) {
          // Removed on purpose (deleted) or already complete: leave it.
          if (existing.deletedAt == null &&
              existing.kind == 'folder' &&
              existing.folderPath == null &&
              course.folderPath != null) {
            // folder_path is local only: not a change to push.
            await (db.update(
              db.courseSources,
            )..where((s) => s.id.equals(id))).write(
              CourseSourcesCompanion(folderPath: Value(course.folderPath)),
            );
          }
          continue;
        }

        final isMoodle = course.source == 'moodle';
        if (isMoodle) {
          final site = course.moodleSiteUrl;
          final moodleId = course.moodleCourseId;
          if (site == null || moodleId == null) continue;
          // A Moodle course is a source of at most one live course (server unique index).
          final taken =
              await (db.select(db.courseSources)..where(
                    (s) =>
                        s.deletedAt.isNull() &
                        s.kind.equals('moodle') &
                        s.moodleSiteUrl.equals(site) &
                        s.moodleCourseId.equals(moodleId),
                  ))
                  .getSingleOrNull();
          if (taken != null) continue;
        }

        await db
            .into(db.courseSources)
            .insert(
              CourseSourcesCompanion.insert(
                id: id,
                courseId: course.id,
                kind: course.source,
                name: '${isMoodle ? 'Moodle' : 'Folder'}: ${course.name}',
                folderPath: Value(isMoodle ? null : course.folderPath),
                moodleSiteUrl: Value(isMoodle ? course.moodleSiteUrl : null),
                moodleCourseId: Value(isMoodle ? course.moodleCourseId : null),
                createdAt: Value(course.createdAt),
                dirty: const Value(true),
              ),
            );
      }
    },
  );
}
