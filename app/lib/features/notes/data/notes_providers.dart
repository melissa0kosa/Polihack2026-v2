import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config.dart';
import '../../../core/db/database.dart';
import '../../../core/db/repositories/drift_notes_repository.dart';
import '../../../core/models/note.dart';
import '../../../core/worker_client/worker_providers.dart';
import '../../../core/worker_client/worker_slide_image_loader.dart';
import '../../demo/data/demo_pack.dart';
import '../../demo/data/demo_pack_providers.dart';
import 'demo_notes.dart';
import 'notes_repository.dart';
import 'slide_image_loader.dart';

/// Notes from the local database (#13), or demo notes with
/// `--dart-define=DEMO_DATA=true`.
final notesRepositoryProvider = Provider<NotesRepository>((ref) {
  if (usesDemoPack(ref) || !AppConfig.fromEnvironment().demoData) {
    return DriftNotesRepository(ref.watch(appDatabaseProvider));
  }
  final repository = demoNotesRepository();
  ref.onDispose(repository.dispose);
  return repository;
});

/// Slide previews for citations, loaded from the worker (#22), or from the
/// demo pack in demo mode. Returns no image when offline or signed out.
final slideImageLoaderProvider = Provider<SlideImageLoader>((ref) {
  final pack = ref.watch(demoPackProvider);
  if (pack != null) return DemoPackSlideImageLoader(pack.directory);
  return WorkerSlideImageLoader(ref.watch(workerClientProvider));
});

final noteProvider = StreamProvider.family<Note?, String>(
  (ref, lectureId) => ref.watch(notesRepositoryProvider).watchNote(lectureId),
);
