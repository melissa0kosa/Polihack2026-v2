import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/features/sources/data/folder_survey.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('survey'));
  tearDown(() => dir.deleteSync(recursive: true));

  void file(String name, {int bytes = 10}) {
    final f = File('${dir.path}${Platform.pathSeparator}$name')
      ..createSync(recursive: true);
    f.writeAsBytesSync(List.filled(bytes, 0));
  }

  test(
    'counts lectures in subfolders, other types, skips temp files',
    () async {
      file('Curs 1.pdf');
      file('week 2${Platform.pathSeparator}Curs 2.pptx');
      file('rec.mp4');
      file('2026.zip');
      file('~\$Curs 1.pptx');
      file('.thumbnail.jpg');
      file('.git${Platform.pathSeparator}x.pdf');
      final s = await surveyFolder(dir.path);
      expect(s.lectures, 3);
      expect(s.others, {'zip': 1});
      expect(s.missing, isFalse);
    },
  );

  test('an empty folder, and a folder with only other files', () async {
    expect(
      (await surveyFolder(dir.path)).nothingFoundReason,
      endsWith('This folder is empty.'),
    );
    file('2026.zip');
    file('notes.docx');
    file('README');
    final s = await surveyFolder(dir.path);
    expect(s.lectures, 0);
    expect(s.otherFiles, contains('1 .zip'));
    expect(s.otherFiles, contains('1 without extension'));
    expect(s.nothingFoundReason, startsWith('We read PDF, PowerPoint'));
  });

  test('too large lecture files are not lectures', () async {
    file('huge.pdf', bytes: 50 * 1024 * 1024 + 1);
    final s = await surveyFolder(dir.path);
    expect(s.lectures, 0);
    expect(s.tooLarge, 1);
    expect(s.nothingFoundReason, contains('1 file is too large'));
    expect(s.nothingFoundReason, isNot(contains('empty')));
  });

  test('a missing folder', () async {
    final s = await surveyFolder('${dir.path}${Platform.pathSeparator}gone');
    expect(s.missing, isTrue);
    expect(s.nothingFoundReason, 'The folder could not be read.');
  });

  test('many other types are summed up', () {
    const s = FolderSurvey(
      others: {'a': 5, 'b': 4, 'c': 3, 'd': 2, 'e': 1, 'f': 1},
    );
    expect(s.otherFiles, '5 .a, 4 .b, 3 .c, 2 .d, 2 other');
  });
}
