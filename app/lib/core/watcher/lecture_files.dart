/// Which files in a watched folder are lectures (issue #14, contracts §3.2).
library;

const _mib = 1024 * 1024;

/// MIME type by extension for the file types the worker accepts.
const _mimeTypes = {
  'pdf': 'application/pdf',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'ogg': 'audio/ogg',
  'oga': 'audio/ogg',
  'opus': 'audio/ogg',
  'wav': 'audio/wav',
  'mp4': 'video/mp4',
};

/// Extensions of files still being written or downloaded.
const _partialExtensions = {
  'tmp',
  'temp',
  'part',
  'partial',
  'crdownload',
  'download',
  'downloading',
  'opdownload',
  'swp',
  'lock',
};

/// The last path segment.
String fileNameOf(String path) {
  final parts = path.split(RegExp(r'[\\/]'));
  return parts.lastWhere((p) => p.isNotEmpty, orElse: () => path);
}

String _extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// True for temp, partial, hidden and Office lock files, which are never lectures.
bool isIgnoredFile(String path) {
  final name = fileNameOf(path);
  if (name.isEmpty || name.startsWith('~') || name.startsWith('.')) {
    return true;
  }
  return _partialExtensions.contains(_extensionOf(name));
}

/// True when [path] is inside a hidden or temp folder below [root] (e.g. `.git`, `~tmp`).
bool isInIgnoredFolder(String root, String path) {
  if (path.length <= root.length) return false;
  final relative = path.substring(root.length);
  final parts = relative.split(RegExp(r'[\\/]')).where((p) => p.isNotEmpty);
  final folders = parts.take(parts.length - 1);
  return folders.any((f) => f.startsWith('.') || f.startsWith('~'));
}

/// The contract MIME type of a lecture file, or null when it is not one.
String? lectureMimeType(String path) {
  if (isIgnoredFile(path)) return null;
  return _mimeTypes[_extensionOf(fileNameOf(path))];
}

/// Largest file the worker accepts for [mimeType].
int maxSizeBytes(String mimeType) =>
    mimeType.startsWith('audio/') || mimeType.startsWith('video/')
    ? 200 * _mib
    : 50 * _mib;

/// Compares names the way people expect: "Lecture 2" before "Lecture 10",
/// case-insensitive.
int naturalCompare(String a, String b) {
  final chunk = RegExp(r'\d+|\D+');
  final x = chunk.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final y = chunk.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final nx = int.tryParse(x[i]);
    final ny = int.tryParse(y[i]);
    final c = nx != null && ny != null
        ? (nx != ny ? nx.compareTo(ny) : x[i].length.compareTo(y[i].length))
        : x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  final byLength = x.length.compareTo(y.length);
  return byLength != 0 ? byLength : a.compareTo(b);
}
