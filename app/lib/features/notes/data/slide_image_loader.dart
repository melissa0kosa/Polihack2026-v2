import 'dart:typed_data';

/// Loads the PNG of one slide for a citation preview
/// (`GET /v1/lectures/{lecture_id}/slides/{slide}`, contracts §3.3).
///
/// The worker client (#22) implements this. Returns null when there is no
/// image (no slides, not found, offline).
abstract interface class SlideImageLoader {
  Future<Uint8List?> load(String lectureId, int slide);
}

/// Used until the worker client exists: never has an image.
class NoSlideImageLoader implements SlideImageLoader {
  const NoSlideImageLoader();

  @override
  Future<Uint8List?> load(String lectureId, int slide) async => null;
}
