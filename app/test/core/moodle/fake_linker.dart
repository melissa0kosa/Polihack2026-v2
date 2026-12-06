import 'package:study_app/core/moodle/moodle_account.dart';

/// What the server does with link_moodle_account / unlink_moodle_account (contracts §2.18).
class FakeLinker implements MoodleAccountLinker {
  /// What the next calls do: `null` succeeds, otherwise this is thrown.
  Object? failWith;
  final linked = <MoodleIdentity>[];
  var unlinks = 0;

  /// Calls in order, e.g. `link` before the token was stored.
  final calls = <String>[];

  @override
  Future<void> link(MoodleIdentity identity) async {
    calls.add('link');
    if (failWith != null) throw failWith!;
    linked.add(identity);
  }

  @override
  Future<void> unlink() async {
    calls.add('unlink');
    if (failWith != null) throw failWith!;
    unlinks++;
  }
}
