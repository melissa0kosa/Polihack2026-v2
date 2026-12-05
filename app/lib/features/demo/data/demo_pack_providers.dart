import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/db/database.dart';
import '../../../core/db/drift_lecture_sink.dart';
import 'demo_pack.dart';

/// The demo pack in demo mode (`DEMO_DATA=true`), or null: not demo mode, or
/// no pack found. `--dart-define=DEMO_PACK=<folder>` points at another pack.
final demoPackProvider = Provider<DemoPack?>((ref) {
  if (!AppConfig.fromEnvironment().demoData) return null;
  final directory = DemoPack.locate(
    override: const String.fromEnvironment('DEMO_PACK'),
  );
  if (directory == null) {
    debugPrint('Demo pack not found: showing the built-in samples.');
    return null;
  }
  try {
    return DemoPack.read(directory);
  } catch (e) {
    debugPrint('Demo pack unreadable, showing the built-in samples: $e');
    return null;
  }
});

/// Loads the pack into the (demo) database once. The data screens start it
/// and show the rows as they arrive.
final demoPackLoadProvider = FutureProvider<void>((ref) async {
  final pack = ref.watch(demoPackProvider);
  if (pack == null) return;
  await pack.loadInto(
    ref.watch(appDatabaseProvider),
    ref.watch(processedLectureSinkProvider),
  );
});

/// Starts loading the pack into the database, when there is one; true when
/// the data comes from it. For the data providers in demo mode.
bool usesDemoPack(Ref ref) {
  if (ref.watch(demoPackProvider) == null) return false;
  ref.listen(demoPackLoadProvider, (_, next) {
    if (next case AsyncError(:final error)) {
      debugPrint('Demo pack could not be loaded: $error');
    }
  });
  return true;
}
