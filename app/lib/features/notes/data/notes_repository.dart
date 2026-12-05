import 'dart:async';

import '../../../core/models/note.dart';

/// Read access to generated notes. The stream emits the current note (or
/// null when there is none yet) and again after each change.
///
/// The local database (#13) and the worker client (#22) implement this.
abstract interface class NotesRepository {
  Stream<Note?> watchNote(String lectureId);
}

/// [NotesRepository] kept in memory, for tests and demo data.
class InMemoryNotesRepository implements NotesRepository {
  InMemoryNotesRepository([Iterable<Note> notes = const []])
    : _notes = {for (final n in notes) n.lectureId: n};

  final Map<String, Note> _notes;
  final _changes = StreamController<void>.broadcast();

  void put(Note note) {
    _notes[note.lectureId] = note;
    if (!_changes.isClosed) _changes.add(null);
  }

  @override
  Stream<Note?> watchNote(String lectureId) {
    StreamSubscription<void>? sub;
    late final StreamController<Note?> controller;
    controller = StreamController<Note?>(
      onListen: () {
        controller.add(_notes[lectureId]);
        sub = _changes.stream.listen((_) => controller.add(_notes[lectureId]));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  Future<void> dispose() => _changes.close();
}
