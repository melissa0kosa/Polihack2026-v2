import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/watcher/lecture_files.dart';

void main() {
  test('lecture file types follow contracts §3.2', () {
    expect(lectureMimeType(r'C:\x\L1.PDF'), 'application/pdf');
    expect(lectureMimeType('/x/deck.pptx'), contains('presentationml'));
    expect(lectureMimeType('/x/rec.mp3'), 'audio/mpeg');
    expect(lectureMimeType('/x/rec.m4a'), 'audio/mp4');
    expect(lectureMimeType('/x/rec.wav'), 'audio/wav');
    expect(lectureMimeType('/x/video.mp4'), 'video/mp4');
    for (final name in ['a.docx', 'a.ppt', 'a', 'pdf', 'a.pdf.txt']) {
      expect(lectureMimeType('/x/$name'), isNull, reason: name);
    }
  });

  test('temp, partial, hidden and lock files are ignored', () {
    for (final name in [
      r'~$deck.pptx',
      '~WRL0001.tmp',
      'a.pdf.crdownload',
      'a.pdf.part',
      'a.PDF.TMP',
      '.hidden.pdf',
      '.~lock.deck.pptx#',
    ]) {
      expect(isIgnoredFile('/x/$name'), isTrue, reason: name);
      expect(lectureMimeType('/x/$name'), isNull, reason: name);
    }
    expect(isIgnoredFile('/x/Lecture 1.pdf'), isFalse);
    expect(isInIgnoredFolder('/x', '/x/.git/a.pdf'), isTrue);
    expect(isInIgnoredFolder(r'C:\x', r'C:\x\~tmp\a.pdf'), isTrue);
    expect(isInIgnoredFolder('/x', '/x/week 1/a.pdf'), isFalse);
    expect(
      isInIgnoredFolder('/x', '/x/.a.pdf'),
      isFalse,
      reason: 'files are checked by isIgnoredFile',
    );
  });

  test('size limits', () {
    expect(maxSizeBytes('application/pdf'), 50 * 1024 * 1024);
    expect(maxSizeBytes('video/mp4'), 200 * 1024 * 1024);
    expect(maxSizeBytes('audio/ogg'), 200 * 1024 * 1024);
  });

  test('natural order', () {
    final names = [
      'Lecture 10.pdf',
      'lecture 2.pdf',
      'Lecture 1.pdf',
      'Intro.pdf',
      'Lecture 02.pdf',
    ];
    names.sort(naturalCompare);
    expect(names, [
      'Intro.pdf',
      'Lecture 1.pdf',
      'lecture 2.pdf',
      'Lecture 02.pdf',
      'Lecture 10.pdf',
    ]);
  });

  test('file name of a path', () {
    expect(fileNameOf(r'C:\a\b\c.pdf'), 'c.pdf');
    expect(fileNameOf('/a/b/'), 'b');
  });
}
