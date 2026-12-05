import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// The app's data folder name before the rename to Sparq (#219).
///
/// On Windows, path_provider names the app-data folder after the exe's
/// ProductName: `%APPDATA%\com.polihack\study_app` until #224, then
/// `%APPDATA%\com.polihack\Sparq`. Without a move, an updated app starts
/// with an empty local database, signed out and with default settings.
const legacyDataFolderName = 'study_app';

/// Moves the data of an older version into the current app-data folder.
///
/// Call once at launch, before anything opens the database, shared
/// preferences or secure storage. Windows only; elsewhere the folder did not
/// change. Never throws: a failed move leaves the old folder as it was.
Future<void> moveLegacyDataFolder() async {
  if (kIsWeb || !Platform.isWindows) return;
  try {
    final current = await getApplicationSupportDirectory();
    final legacy = Directory(
      '${current.parent.path}${Platform.pathSeparator}$legacyDataFolderName',
    );
    final moved = await moveDataFolder(from: legacy, to: current);
    if (moved > 0) {
      debugPrint('Data folder: moved $moved item(s) from ${legacy.path}');
    }
  } catch (e) {
    debugPrint('Data folder: could not move the old data: $e');
  }
}

/// Moves every file and folder in [from] into [to], keeping anything that is
/// already in [to] (it is never overwritten). Deletes [from] once it is
/// empty. Returns how many items were moved.
///
/// Items are moved by name, so a database keeps its `-wal` / `-shm` files
/// next to it, and folders (e.g. downloaded Moodle files) move whole.
@visibleForTesting
Future<int> moveDataFolder({
  required Directory from,
  required Directory to,
}) async {
  if (!await from.exists()) return 0;
  if (_same(from, to)) return 0;
  await to.create(recursive: true);

  var moved = 0;
  await for (final item in from.list(followLinks: false)) {
    final name = item.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    final target = '${to.path}${Platform.pathSeparator}$name';
    if (await FileSystemEntity.type(target, followLinks: false) !=
        FileSystemEntityType.notFound) {
      // The current folder already has it: keep the newer data.
      continue;
    }
    try {
      await item.rename(target);
      moved++;
    } on FileSystemException catch (e) {
      // Leave it in the old folder rather than lose it.
      debugPrint('Data folder: could not move $name: $e');
    }
  }

  if (await from.list().isEmpty) {
    await from.delete();
  }
  return moved;
}

bool _same(Directory a, Directory b) =>
    a.absolute.path.toLowerCase() == b.absolute.path.toLowerCase();
