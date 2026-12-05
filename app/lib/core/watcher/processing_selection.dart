import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../db/database.dart';

/// Moodle courses the student chose to process (issue #90). A Moodle sign-in can import
/// hundreds of lectures, so their lectures wait (`pending`) until the course is chosen.
/// Watched-folder courses are always processed. Saved on this device, never synced.
///
/// A device that has never saved a choice (e.g. the student set it up on another device, and
/// the courses came down through sync) uses [inferred] instead: the courses the student already
/// works with there (#266). The first choice saved on this device starts from that set.
class ProcessingSelection {
  ProcessingSelection({
    Future<Directory> Function()? directory,
    Future<Set<String>> Function()? inferred,
  }) : _directory = directory ?? getApplicationSupportDirectory,
       _inferred = inferred; // ignore: prefer_initializing_formals

  final Future<Directory> Function() _directory;
  final Future<Set<String>> Function()? _inferred;
  final _changes = StreamController<Set<String>>.broadcast();

  /// The saved choice, once read; null while none is saved on this device.
  Set<String>? _current;

  Future<File> get _file async => File(
    '${(await _directory()).path}${Platform.pathSeparator}processing_courses.json',
  );

  /// Ids of the chosen courses.
  Future<Set<String>> load() async {
    if (_current != null) return _current!;
    try {
      final file = await _file;
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        final ids = json is Map ? json['course_ids'] : null;
        if (ids is List) return _current = {...ids.whereType<String>()};
        return _current = <String>{};
      }
    } catch (e) {
      debugPrint('Processing selection unreadable, none chosen: $e');
      return _current = <String>{};
    }
    // Nothing saved on this device: not cached, so courses that come down through sync later
    // still count.
    return _inferredNow();
  }

  Future<Set<String>> _inferredNow() async {
    final inferred = _inferred;
    if (inferred == null) return <String>{};
    try {
      return {...await inferred()};
    } catch (e) {
      debugPrint(
        'Processing selection: could not infer the chosen courses: $e',
      );
      return <String>{};
    }
  }

  Future<bool> isChosen(String courseId) async =>
      (await load()).contains(courseId);

  /// Chooses (or un-chooses) a course for processing.
  Future<void> setChosen(String courseId, {required bool chosen}) async {
    final next = {...await load()};
    if (chosen ? !next.add(courseId) : !next.remove(courseId)) return;
    _current = next;
    final file = await _file;
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode({'course_ids': next.toList()..sort()}));
    if (!_changes.isClosed) _changes.add(Set.unmodifiable(next));
  }

  /// The chosen ids now and after every change.
  Stream<Set<String>> watch() {
    StreamSubscription<Set<String>>? sub;
    late final StreamController<Set<String>> controller;
    controller = StreamController(
      onListen: () {
        sub = _changes.stream.listen(controller.add);
        load().then((ids) {
          if (!controller.isClosed) controller.add(Set.unmodifiable(ids));
        });
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  Future<void> dispose() => _changes.close();
}

/// Moodle courses the student already works with: one of their lectures got past `pending`
/// (processed here or on another device), or the course has a study plan. Used on a device
/// with no saved choice (#266).
Future<Set<String>> coursesInUse(AppDatabase db) async {
  final rows = await db
      .customSelect(
        'SELECT c.id FROM courses c '
        "WHERE c.source = 'moodle' AND c.deleted_at IS NULL AND ("
        '  EXISTS (SELECT 1 FROM lectures l WHERE l.course_id = c.id '
        "    AND l.deleted_at IS NULL AND l.status <> 'pending') "
        '  OR EXISTS (SELECT 1 FROM study_plans p WHERE p.course_id = c.id '
        '    AND p.deleted_at IS NULL))',
        readsFrom: {db.courses, db.lectures, db.studyPlans},
      )
      .get();
  return {for (final r in rows) r.read<String>('id')};
}

final processingSelectionProvider = Provider<ProcessingSelection>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final selection = ProcessingSelection(inferred: () => coursesInUse(db));
  ref.onDispose(selection.dispose);
  return selection;
});

/// For a "Process this course" button: `ref.watch(chosenCoursesProvider)` to show it, and
/// `ref.read(processingSelectionProvider).setChosen(courseId, chosen: true)` to choose.
final chosenCoursesProvider = StreamProvider<Set<String>>(
  (ref) => ref.watch(processingSelectionProvider).watch(),
);
