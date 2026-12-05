/// Where a piece of generated content came from (contracts §2.4).
class Citation {
  const Citation({
    required this.lectureId,
    this.slide,
    this.startSec,
    this.endSec,
    this.quote,
  });

  factory Citation.fromJson(Map<String, Object?> json) => Citation(
    lectureId: json['lecture_id'] as String? ?? '',
    slide: (json['slide'] as num?)?.toInt(),
    startSec: (json['start_sec'] as num?)?.toDouble(),
    endSec: (json['end_sec'] as num?)?.toDouble(),
    quote: json['quote'] as String?,
  );

  final String lectureId;

  /// 1-based slide or PDF page.
  final int? slide;
  final double? startSec;
  final double? endSec;

  /// Short verbatim excerpt, max 200 characters.
  final String? quote;

  /// "Slide 12", "30:34", "Slide 12 · 30:34", or "Source" if neither is set.
  String get label {
    final parts = [
      if (slide != null) 'Slide $slide',
      if (startSec != null) formatTimestamp(startSec!),
    ];
    return parts.isEmpty ? 'Source' : parts.join(' · ');
  }

  Map<String, Object?> toJson() => {
    'lecture_id': lectureId,
    if (slide != null) 'slide': slide,
    if (startSec != null) 'start_sec': startSec,
    if (endSec != null) 'end_sec': endSec,
    if (quote != null) 'quote': quote,
  };
}

/// Seconds as "mm:ss", or "h:mm:ss" from one hour (contracts §2.4).
String formatTimestamp(num seconds) {
  final total = seconds.isFinite && seconds > 0 ? seconds.floor() : 0;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// Parses a JSON list of citations, skipping malformed entries.
List<Citation> parseCitations(Object? raw) => [
  if (raw is List)
    for (final item in raw)
      if (item is Map<String, Object?>) Citation.fromJson(item),
];
