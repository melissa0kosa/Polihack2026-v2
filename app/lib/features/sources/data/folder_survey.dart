import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/watcher/lecture_files.dart';

/// What a folder holds, as the folder watcher would see it (#178): how many
/// files are lectures, and what the other files are. Lets the screens tell
/// "still looking" from "nothing here", and say why.
class FolderSurvey {
  const FolderSurvey({
    this.lectures = 0,
    this.tooLarge = 0,
    this.others = const {},
    this.missing = false,
  });

  /// Files that become lectures.
  final int lectures;

  /// Lecture types over the size limit (50 MB documents, 200 MB audio/video).
  final int tooLarge;

  /// Other files by extension (`zip`, `docx`, … and `''` for none).
  final Map<String, int> others;

  /// The folder does not exist (or cannot be read).
  final bool missing;

  /// "1 .zip, 2 .docx" (most common first), or null when there are none.
  String? get otherFiles {
    if (others.isEmpty) return null;
    final sorted = others.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final shown = sorted
        .take(4)
        .map(
          (e) =>
              '${e.value} ${e.key.isEmpty ? 'without extension' : '.${e.key}'}',
        );
    final rest = sorted.skip(4).fold(0, (n, e) => n + e.value);
    return [...shown, if (rest > 0) '$rest other'].join(', ');
  }

  /// Why no lectures were found, for the student.
  String get nothingFoundReason {
    if (missing) return 'The folder could not be read.';
    final parts = [
      'We read PDF, PowerPoint (.pptx), audio (MP3, M4A, WAV, OGG) and '
          'MP4 files.',
      if (tooLarge > 0)
        '$tooLarge ${tooLarge == 1 ? 'file is' : 'files are'} too large '
            '(over 50 MB, or 200 MB for audio and video).',
      switch (otherFiles) {
        null when tooLarge == 0 => 'This folder is empty.',
        null => null,
        final files => 'This folder has: $files.',
      },
    ];
    return parts.nonNulls.join(' ');
  }
}

/// Files looked at before giving up, so a huge folder can't hang the screen.
const _maxEntries = 20000;

Future<FolderSurvey> surveyFolder(String path) async {
  final dir = Directory(path);
  if (!await dir.exists()) return const FolderSurvey(missing: true);
  var lectures = 0;
  var tooLarge = 0;
  final others = <String, int>{};
  var seen = 0;
  try {
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      if (++seen > _maxEntries) break;
      final file = entity.path;
      if (isIgnoredFile(file) || isInIgnoredFolder(path, file)) continue;
      final mime = lectureMimeType(file);
      if (mime == null) {
        final name = fileNameOf(file);
        final dot = name.lastIndexOf('.');
        final ext = dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
        others[ext] = (others[ext] ?? 0) + 1;
      } else if (await entity.length() > maxSizeBytes(mime)) {
        tooLarge++;
      } else {
        lectures++;
      }
    }
  } on FileSystemException {
    if (lectures == 0 && others.isEmpty) {
      return const FolderSurvey(missing: true);
    }
  }
  return FolderSurvey(lectures: lectures, tooLarge: tooLarge, others: others);
}

/// Surveys a folder; override in tests.
final folderSurveyorProvider = Provider<Future<FolderSurvey> Function(String)>(
  (ref) => surveyFolder,
);

/// The survey of one folder path, for screens that show it.
final folderSurveyProvider = FutureProvider.autoDispose
    .family<FolderSurvey, String>(
      (ref, path) => ref.watch(folderSurveyorProvider)(path),
    );
