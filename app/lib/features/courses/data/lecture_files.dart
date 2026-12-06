import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/db/repositories/drift_courses_repository.dart';
import '../../../core/storage/lecture_file_uploader.dart';
import '../../demo/data/demo_pack_providers.dart';
import 'courses_providers.dart';

export '../../../core/storage/lecture_file_uploader.dart'
    show
        CloudFileState,
        FileOpenError,
        FileOpenException,
        fileUploadSettingsProvider;

/// Where lecture files are and how to open them, for the screens (#263).
class LectureFiles {
  const LectureFiles({
    required this.watchState,
    required this.localPath,
    required this.launch,
  });

  /// Where a source file is, now and after every change.
  final Stream<CloudFileState> Function(String sourceFileId) watchState;

  /// A local path to a lecture's file, downloaded when needed. Throws
  /// [FileOpenException].
  final Future<String> Function(String lectureId) localPath;

  /// Opens a local file in its default app; true when it opened.
  final Future<bool> Function(String path) launch;

  /// Opens a lecture's file. Null when it opened, else the message to show.
  Future<String?> open(String lectureId) async {
    final String path;
    try {
      path = await localPath(lectureId);
    } on FileOpenException catch (e) {
      return fileOpenErrorText(e.error);
    } catch (_) {
      return 'Could not open the file. Try again.';
    }
    return await launch(path)
        ? null
        : 'No app on this computer could open the file.';
  }
}

/// The lecture-file actions, or null in demo mode: the built-in samples are
/// not in the local database, and the demo pack's lectures have no files on
/// this device or in the cloud (#296).
final lectureFilesProvider = Provider<LectureFiles?>((ref) {
  if (ref.watch(demoPackProvider) != null ||
      ref.watch(coursesRepositoryProvider) is! DriftCoursesRepository) {
    return null;
  }
  final uploader = ref.watch(lectureFileUploaderProvider);
  return LectureFiles(
    watchState: uploader.watchState,
    localPath: uploader.openLectureFile,
    launch: (path) async {
      try {
        return await launchUrl(Uri.file(path));
      } catch (_) {
        return false;
      }
    },
  );
});

/// Where one source file is; nothing while there are no files to show.
final cloudFileStateProvider = StreamProvider.autoDispose
    .family<CloudFileState?, String>((ref, sourceFileId) {
      final files = ref.watch(lectureFilesProvider);
      if (files == null) return Stream.value(null);
      return files.watchState(sourceFileId);
    });

/// The per-device "Upload lecture files to the cloud" switch.
final fileUploadEnabledProvider = StreamProvider.autoDispose<bool>(
  (ref) => ref.watch(fileUploadSettingsProvider).watch(),
);

/// Short message for a file that could not be opened.
String fileOpenErrorText(FileOpenError error) => switch (error) {
  FileOpenError.deleted => 'The file of this lecture was deleted.',
  FileOpenError.notInCloud =>
    'The file is on another device and not in the cloud yet.',
  FileOpenError.signedOut => 'Sign in to open the copy in the cloud.',
  FileOpenError.offline =>
    'Could not download the file. Check your connection and try again.',
};
