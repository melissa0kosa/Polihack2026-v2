import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../../features/notes/data/notes_repository.dart';
import '../../models/note.dart';
import '../database.dart';

/// [NotesRepository] on the local database.
///
/// A lecture has one live note per output language (contracts §2.5). The note in the lecture's
/// current output language is preferred; otherwise the newest one is shown.
class DriftNotesRepository implements NotesRepository {
  DriftNotesRepository(this._db);

  final AppDatabase _db;

  @override
  Stream<Note?> watchNote(String lectureId) {
    final query =
        _db.select(_db.notes).join([
            leftOuterJoin(
              _db.lectures,
              _db.lectures.id.equalsExp(_db.notes.lectureId),
            ),
          ])
          ..where(
            _db.notes.lectureId.equals(lectureId) &
                _db.notes.deletedAt.isNull(),
          )
          ..orderBy([
            OrderingTerm.desc(
              _db.notes.language.equalsExp(_db.lectures.outputLanguage),
            ),
            OrderingTerm.desc(_db.notes.generatedAt),
          ])
          ..limit(1);
    return query.watch().map(
      (rows) =>
          rows.isEmpty ? null : noteFromRow(rows.first.readTable(_db.notes)),
    );
  }
}

Note noteFromRow(NoteRow row) => Note(
  id: row.id,
  lectureId: row.lectureId,
  language: row.language,
  content: NoteContent.fromJson(decodeJsonObject(row.content)),
  verified: row.verified,
  model: row.model,
  generatedAt: row.generatedAt.toUtc(),
);

/// Decodes stored JSON text, or `{}` when it is not a JSON object (a broken row must not crash
/// the screen; NoteContent renders missing parts as empty).
Map<String, Object?> decodeJsonObject(String text) {
  try {
    final value = jsonDecode(text);
    if (value is Map<String, Object?>) return value;
  } on FormatException catch (e) {
    debugPrint('Invalid JSON in local database: $e');
  }
  return const {};
}

/// Decodes stored JSON text, or `[]` when it is not a JSON array.
List<Object?> decodeJsonList(String text) {
  try {
    final value = jsonDecode(text);
    if (value is List<Object?>) return value;
  } on FormatException catch (e) {
    debugPrint('Invalid JSON in local database: $e');
  }
  return const [];
}
