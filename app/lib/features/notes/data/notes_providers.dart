import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/note.dart';
import '../../../core/worker_client/worker_providers.dart';
import '../../../core/worker_client/worker_slide_image_loader.dart';
import 'demo_notes.dart';
import 'notes_repository.dart';
import 'slide_image_loader.dart';

/// Demo notes for now; #13 / #22 replace this provider's body.
final notesRepositoryProvider = Provider<NotesRepository>((ref) {
  final repository = demoNotesRepository();
  ref.onDispose(repository.dispose);
  return repository;
});

/// Slide previews for citations, loaded from the worker (#22). Returns no
/// image when offline or signed out.
final slideImageLoaderProvider = Provider<SlideImageLoader>(
  (ref) => WorkerSlideImageLoader(ref.watch(workerClientProvider)),
);

final noteProvider = StreamProvider.family<Note?, String>(
  (ref, lectureId) => ref.watch(notesRepositoryProvider).watchNote(lectureId),
);
