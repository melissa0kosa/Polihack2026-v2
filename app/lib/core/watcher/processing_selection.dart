import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// Moodle courses the student chose to process (issue #90). A Moodle sign-in can import
/// hundreds of lectures, so their lectures wait (`pending`) until the course is chosen.
/// Watched-folder courses are always processed. Local to this device, never synced.
class ProcessingSelection {
  ProcessingSelection({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  final _changes = StreamController<Set<String>>.broadcast();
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
      }
    } catch (e) {
      debugPrint('Processing selection unreadable, none chosen: $e');
    }
    return _current = <String>{};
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

final processingSelectionProvider = Provider<ProcessingSelection>((ref) {
  final selection = ProcessingSelection();
  ref.onDispose(selection.dispose);
  return selection;
});

/// For a "Process this course" button: `ref.watch(chosenCoursesProvider)`.
final chosenCoursesProvider = StreamProvider<Set<String>>(
  (ref) => ref.watch(processingSelectionProvider).watch(),
);
