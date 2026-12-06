import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/models/course.dart';

const _key = 'courses.order';

/// The order the user dragged their courses into, as course ids. Saved on
/// this device. Courses not in it (new ones) come after, in their usual order.
class CourseOrderNotifier extends Notifier<List<String>> {
  bool _changed = false;

  @override
  List<String> build() {
    _load();
    return const [];
  }

  Future<SharedPreferences?> _store() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null; // No store (widget tests): the order lasts this run.
    }
  }

  Future<void> _load() async {
    final ids = (await _store())?.getStringList(_key);
    if (ids != null && !_changed) state = ids;
  }

  /// Moves the course at [from] in [shown] (the list as displayed) so it
  /// ends up at [to], and saves the new order.
  Future<void> move(List<Course> shown, int from, int to) async {
    final ids = [for (final c in shown) c.id];
    ids.insert(to, ids.removeAt(from));
    _changed = true;
    state = ids;
    await (await _store())?.setStringList(_key, ids);
  }
}

final courseOrderProvider = NotifierProvider<CourseOrderNotifier, List<String>>(
  CourseOrderNotifier.new,
);

/// [courses] in the saved [order]; the rest keep their order, after.
List<Course> inOrder(List<Course> courses, List<String> order) {
  final rank = {for (final (i, id) in order.indexed) id: i};
  final known = [
    for (final c in courses)
      if (rank.containsKey(c.id)) c,
  ]..sort((a, b) => rank[a.id]!.compareTo(rank[b.id]!));
  return [
    ...known,
    for (final c in courses)
      if (!rank.containsKey(c.id)) c,
  ];
}
