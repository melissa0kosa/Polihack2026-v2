import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/features/sources/data/moodle_auth.dart';
import 'package:study_app/features/sources/data/moodle_url.dart';
import 'package:study_app/features/sources/data/watched_folders.dart';

void main() {
  group('normalizeMoodleUrl', () {
    test('accepts and cleans common inputs', () {
      final cases = {
        'moodle.uni.edu': 'https://moodle.uni.edu',
        '  https://moodle.uni.edu/  ': 'https://moodle.uni.edu',
        'https://moodle.uni.edu/login/index.php?x=1#y':
            'https://moodle.uni.edu',
        'https://uni.edu/moodle/my/': 'https://uni.edu/moodle',
        'http://localhost:8080/moodle': 'http://localhost:8080/moodle',
        'https://elearning.utcluj.ro/moodle/index.php':
            'https://elearning.utcluj.ro/moodle',
      };
      cases.forEach((input, expected) {
        expect(normalizeMoodleUrl(input), expected, reason: input);
      });
    });

    test('rejects unusable inputs', () {
      for (final bad in [
        '',
        '   ',
        'moodle',
        'ftp://moodle.uni.edu',
        'https://',
        'not a url',
      ]) {
        expect(normalizeMoodleUrl(bad), isNull, reason: bad);
      }
    });
  });

  test('every error code has a message', () {
    for (final code in MoodleErrorCode.values) {
      expect(moodleErrorMessage(code), isNotEmpty);
    }
    expect(
      moodleErrorMessage(MoodleErrorCode.ssoRequired),
      contains('security key'),
    );
  });

  group('folders', () {
    test('normalizeFolderPath and name', () {
      expect(normalizeFolderPath(r' C:\Courses\Algo\ '), r'C:\Courses\Algo');
      expect(normalizeFolderPath(r'C:\'), r'C:\');
      expect(normalizeFolderPath('/home/me/algo//'), '/home/me/algo');
      expect(normalizeFolderPath('/'), '/');
      expect(
        const WatchedFolder(id: '1', path: r'C:\OneDrive\Teams\Algo').name,
        'Algo',
      );
      expect(const WatchedFolder(id: '1', path: r'C:\').name, 'C:');
    });

    test('adding validates existence, duplicates and nesting', () async {
      final existing = {r'C:\Courses', r'C:\Courses\Algo', r'D:\Other'};
      final service = InMemoryWatchedFoldersService(exists: existing.contains);
      addTearDown(service.dispose);

      await expectLater(
        service.addFolder(r'C:\Nope'),
        throwsA(
          isA<FolderException>().having(
            (e) => e.code,
            'code',
            FolderErrorCode.notFound,
          ),
        ),
      );
      await expectLater(
        service.addFolder('  '),
        throwsA(isA<FolderException>()),
      );

      await service.addFolder(r'C:\Courses\');
      await expectLater(
        service.addFolder(r'c:\courses'),
        throwsA(
          isA<FolderException>().having(
            (e) => e.code,
            'code',
            FolderErrorCode.alreadyWatched,
          ),
        ),
      );
      await expectLater(
        service.addFolder(r'C:\Courses\Algo'),
        throwsA(
          isA<FolderException>()
              .having((e) => e.code, 'code', FolderErrorCode.insideWatched)
              .having((e) => e.containedIn, 'containedIn', r'C:\Courses')
              .having(
                (e) => e.message,
                'message',
                contains('inside “Courses”'),
              ),
        ),
      );
      await service.addFolder(r'D:\Other');

      final folders = await service.watchFolders().first;
      expect(folders.map((f) => f.path), [r'C:\Courses', r'D:\Other']);

      await service.removeFolder(folders.first.id);
      expect((await service.watchFolders().first).map((f) => f.name), [
        'Other',
      ]);
    });

    test('folders that disappear are reported as missing', () async {
      final existing = {r'C:\Algo'};
      final service = InMemoryWatchedFoldersService(exists: existing.contains);
      addTearDown(service.dispose);
      await service.addFolder(r'C:\Algo');
      existing.clear();
      final folder = (await service.watchFolders().first).single;
      expect(folder.status, FolderStatus.missing);
    });
  });

  group('FakeMoodleAuthService', () {
    late FakeMoodleAuthService service;
    setUp(() => service = FakeMoodleAuthService(delay: Duration.zero));
    tearDown(() => service.dispose());

    Matcher fails(MoodleErrorCode code) =>
        throwsA(isA<MoodleAuthException>().having((e) => e.code, 'code', code));

    test('password sign-in, SSO and errors', () async {
      await expectLater(
        service.signIn(
          siteUrl: 'https://m.uni.edu',
          username: 'x',
          password: 'y',
        ),
        fails(MoodleErrorCode.invalidLogin),
      );
      await expectLater(
        service.signIn(
          siteUrl: 'https://sso.uni.edu',
          username: 'demo',
          password: 'demo',
        ),
        fails(MoodleErrorCode.ssoRequired),
      );
      await expectLater(
        service.signIn(
          siteUrl: 'https://offline.uni.edu',
          username: 'demo',
          password: 'demo',
        ),
        fails(MoodleErrorCode.network),
      );
      final c = await service.signIn(
        siteUrl: 'https://m.uni.edu',
        username: 'demo',
        password: 'demo',
      );
      expect(c.siteName, 'm.uni.edu');
      expect(await service.watchConnection().first, isNotNull);
      await service.signOut();
      expect(await service.watchConnection().first, isNull);
    });

    test('token sign-in', () async {
      await expectLater(
        service.signInWithToken(siteUrl: 'https://m.uni.edu', token: 'short'),
        fails(MoodleErrorCode.invalidLogin),
      );
      final c = await service.signInWithToken(
        siteUrl: 'https://sso.uni.edu',
        token: 'a' * 32,
      );
      expect(c.siteUrl, 'https://sso.uni.edu');
    });
  });
}
