import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/watcher/parent_folders.dart';

void main() {
  late Directory state;
  final sep = Platform.pathSeparator;

  setUp(() => state = Directory.systemTemp.createTempSync('parent_folders'));
  tearDown(() => state.deleteSync(recursive: true));

  ParentFolders create() => ParentFolders(directory: () async => state);

  test('kept across app runs, with skipped team folders', () async {
    await create().add('${state.path}${sep}Teams');
    await create().skip('${state.path}${sep}Teams${sep}PS - General');

    final parents = await create().load();
    expect(parents.single.path, '${state.path}${sep}Teams');
    expect(
      ParentFolders.isSkipped(
        parents.single,
        '${state.path}${sep}Teams${sep}PS - General',
      ),
      isTrue,
    );
  });

  test('picking a parent again forgets what was skipped', () async {
    final store = create();
    await store.add('${state.path}${sep}Teams');
    await store.skip('${state.path}${sep}Teams${sep}PS - General');
    await store.add('${state.path}${sep}Teams');
    expect((await store.load()).single.skipped, isEmpty);
  });

  test('a folder that is not in a parent is not recorded as skipped', () async {
    final store = create();
    await store.add('${state.path}${sep}Teams');
    await store.skip('${state.path}${sep}Other${sep}Algebra');
    expect((await store.load()).single.skipped, isEmpty);
  });

  test('an unreadable file means no parent folders', () async {
    File('${state.path}${sep}parent_folders.json').writeAsStringSync('{oops');
    expect(await create().load(), isEmpty);
    File('${state.path}${sep}parent_folders.json').writeAsStringSync('[1, 2]');
    expect(await create().load(), isEmpty);
  });
}
