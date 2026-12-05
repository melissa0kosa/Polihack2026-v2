import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/note.dart';
import 'demo_notes.dart';
import 'notes_repository.dart';
import 'slide_image_loader.dart';

/// Demo notes for now; #13 / #22 replace this provider's body.
final notesRepositoryProvider = Provider<NotesRepository>((ref) {
  final repository = demoNotesRepository();
  ref.onDispose(repository.dispose);
  return repository;
});

/// Slide previews for citations; the worker client (#22) replaces this.
final slideImageLoaderProvider = Provider<SlideImageLoader>(
  (ref) => const NoSlideImageLoader(),
);

final noteProvider = StreamProvider.family<Note?, String>(
  (ref, lectureId) => ref.watch(notesRepositoryProvider).watchNote(lectureId),
);
