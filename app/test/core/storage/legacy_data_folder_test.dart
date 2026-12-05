import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/storage/legacy_data_folder.dart';

void main() {
  late Directory root;
  late Directory legacy;
  late Directory current;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('data_folder_test');
    legacy = Directory('${root.path}/study_app');
    current = Directory('${root.path}/Sparq');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  File file(Directory dir, String name) => File('${dir.path}/$name');

  Future<void> write(Directory dir, String name, String text) async {
    await file(dir, name).create(recursive: true);
    await file(dir, name).writeAsString(text);
  }

  test('no old folder: nothing happens', () async {
    expect(await moveDataFolder(from: legacy, to: current), 0);
    expect(await current.exists(), isFalse);
  });

  test('first start after the rename: everything moves', () async {
    await write(legacy, 'study_app.sqlite', 'db');
    await write(legacy, 'study_app.sqlite-wal', 'wal');
    await write(legacy, 'shared_preferences.json', '{"theme":"dark"}');
    await write(legacy, 'flutter_secure_storage.dat', 'token');
    await write(legacy, 'moodle/course/slides.pdf', 'pdf');

    // Five items: four files and the moodle folder.
    expect(await moveDataFolder(from: legacy, to: current), 5);

    expect(await file(current, 'study_app.sqlite').readAsString(), 'db');
    expect(await file(current, 'study_app.sqlite-wal').readAsString(), 'wal');
    expect(
      await file(current, 'shared_preferences.json').readAsString(),
      '{"theme":"dark"}',
    );
    expect(
      await file(current, 'flutter_secure_storage.dat').readAsString(),
      'token',
    );
    // Folders move whole.
    expect(
      await file(current, 'moodle/course/slides.pdf').readAsString(),
      'pdf',
    );
    // The emptied old folder is removed.
    expect(await legacy.exists(), isFalse);
  });

  test(
    'the current folder already has data: it is never overwritten',
    () async {
      await write(legacy, 'study_app.sqlite', 'old db');
      await write(legacy, 'flutter_secure_storage.dat', 'old token');
      await write(current, 'study_app.sqlite', 'new db');

      expect(await moveDataFolder(from: legacy, to: current), 1);

      expect(await file(current, 'study_app.sqlite').readAsString(), 'new db');
      expect(
        await file(current, 'flutter_secure_storage.dat').readAsString(),
        'old token',
      );
      // What could not move stays in the old folder, which is kept.
      expect(await file(legacy, 'study_app.sqlite').readAsString(), 'old db');
    },
  );

  test('running again after the move changes nothing', () async {
    await write(legacy, 'study_app.sqlite', 'db');
    await moveDataFolder(from: legacy, to: current);
    expect(await moveDataFolder(from: legacy, to: current), 0);
    expect(await file(current, 'study_app.sqlite').readAsString(), 'db');
  });

  test('an empty old folder is just removed', () async {
    await legacy.create();
    expect(await moveDataFolder(from: legacy, to: current), 0);
    expect(await legacy.exists(), isFalse);
  });

  test('same folder: nothing happens', () async {
    await write(legacy, 'study_app.sqlite', 'db');
    expect(await moveDataFolder(from: legacy, to: legacy), 0);
    expect(await file(legacy, 'study_app.sqlite').readAsString(), 'db');
  });
}
