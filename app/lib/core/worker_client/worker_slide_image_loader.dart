import 'dart:typed_data';

import '../../features/notes/data/slide_image_loader.dart';
import 'worker_client.dart';
import 'worker_models.dart';

/// [SlideImageLoader] backed by `GET /v1/lectures/{id}/slides/{n}`.
///
/// Returns null when the slide does not exist, the user is signed out or the
/// worker cannot be reached, so the citation dialog simply shows no image.
/// Keeps the most recent slides in memory.
class WorkerSlideImageLoader implements SlideImageLoader {
  WorkerSlideImageLoader(this.client, {this.cacheSize = 40});

  final WorkerClient client;
  final int cacheSize;
  final _cache = <String, Uint8List>{}; // insertion-ordered: oldest first

  @override
  Future<Uint8List?> load(String lectureId, int slide) async {
    final key = '$lectureId/$slide';
    final cached = _cache.remove(key);
    if (cached != null) return _cache[key] = cached; // move to most recent
    try {
      final bytes = await client.getSlide(lectureId, slide);
      if (bytes != null) {
        _cache[key] = bytes;
        if (_cache.length > cacheSize) _cache.remove(_cache.keys.first);
      }
      return bytes;
    } on WorkerException {
      return null; // offline, signed out, not processed yet
    }
  }
}
