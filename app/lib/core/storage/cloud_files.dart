import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

/// The private bucket for lecture files (contracts §2.17, #188).
const lectureFilesBucket = 'lecture-files';

/// The cloud copies of lecture files. Paths are `{user_id}/{sha256}`.
abstract interface class CloudFiles {
  Future<bool> exists(String path);

  /// Uploads [file]; an object already at [path] counts as done (same bytes, same hash).
  Future<void> upload(String path, File file, String mimeType);

  /// Downloads [path] into [target], replacing it only once the download is complete.
  Future<void> download(String path, File target);

  Future<void> remove(List<String> paths);
}

/// [CloudFiles] on Supabase Storage, as the signed-in user (storage RLS: own folder only).
class SupabaseCloudFiles implements CloudFiles {
  SupabaseCloudFiles(this._storage);

  final SupabaseStorageClient _storage;

  StorageFileApi get _bucket => _storage.from(lectureFilesBucket);

  @override
  Future<bool> exists(String path) => _bucket.exists(path);

  @override
  Future<void> upload(String path, File file, String mimeType) async {
    try {
      await _bucket.upload(
        path,
        file,
        fileOptions: FileOptions(contentType: mimeType),
      );
    } on StorageException catch (e) {
      // Uploaded meanwhile, e.g. from another device: the same bytes are there.
      if (e.statusCode == '409' || e.message.contains('already exists')) {
        return;
      }
      rethrow;
    }
  }

  @override
  Future<void> download(String path, File target) async {
    final bytes = await _bucket.download(path);
    await target.parent.create(recursive: true);
    final part = File('${target.path}.part');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(target.path);
  }

  @override
  Future<void> remove(List<String> paths) => _bucket.remove(paths);
}
