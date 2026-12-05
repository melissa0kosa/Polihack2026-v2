import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/onboarding/subject_matcher.dart';
import 'package:study_app/core/watcher/processing_selection.dart';
import 'package:study_app/features/onboarding/data/onboarding_providers.dart';
import 'package:study_app/features/sources/data/sources_providers.dart';
import 'package:study_app/features/sources/data/watched_folders.dart';

void main() {
  late Directory dir;
  late ProcessingSelection selection;
  late InMemoryWatchedFoldersService folders;
  late ProviderContainer container;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('onboarding_test');
    selection = ProcessingSelection(directory: () async => dir);
    folders = InMemoryWatchedFoldersService();
    container = ProviderContainer(
      overrides: [
        processingSelectionProvider.overrideWithValue(selection),
        watchedFoldersServiceProvider.overrideWithValue(folders),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await selection.dispose();
    await folders.dispose();
    await dir.delete(recursive: true);
  });

  test('starting a Moodle course chooses it for processing (#90)', () async {
    final id = await container
        .read(courseSetupProvider)
        .start(
          const MatchCandidate(
            source: MatchSource.moodle,
            name: 'Algorithms',
            courseId: 'moodle-42',
          ),
        );
    expect(id, 'moodle-42');
    expect(await selection.isChosen('moodle-42'), isTrue);
  });

  test('a watched-folder course is not added to the Moodle choice', () async {
    await container
        .read(courseSetupProvider)
        .start(
          const MatchCandidate(
            source: MatchSource.folder,
            name: 'Algorithms',
            courseId: 'f1',
          ),
        );
    expect(await selection.load(), isEmpty);
  });
}
