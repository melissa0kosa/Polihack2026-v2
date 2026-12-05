import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/moodle/moodle_account.dart';
import 'package:study_app/core/moodle/moodle_client.dart';
import 'package:study_app/features/sources/data/moodle_auth.dart';

import 'fake_moodle.dart';

void main() {
  late FakeMoodle moodle;
  late InMemoryMoodleTokenStore store;
  late MoodleAccountService service;

  setUp(() async {
    moodle = await FakeMoodle.start();
    store = InMemoryMoodleTokenStore();
    service = MoodleAccountService(store: store);
  });
  tearDown(() async {
    await service.dispose();
    await moodle.close();
  });

  Matcher fails(MoodleErrorCode code) =>
      throwsA(isA<MoodleAuthException>().having((e) => e.code, 'code', code));

  group('sign in with password', () {
    test('stores the token and account, never the password', () async {
      final c = await service.signIn(
        siteUrl: '${moodle.url}/login/index.php',
        username: ' student ',
        password: 'sandbox24',
      );
      expect(c.siteUrl, moodle.url);
      expect(c.siteName, 'Fake Moodle');
      expect(c.userFullName, 'Sam Student');

      expect(store.value, isNot(contains('sandbox24')));
      final saved = jsonDecode(store.value!) as Map;
      expect(saved['token'], moodle.token);
      expect(saved['user_id'], 4);
      expect((await service.account())!.token, moodle.token);
    });

    test('wrong password', () async {
      await expectLater(
        service.signIn(siteUrl: moodle.url, username: 'student', password: 'x'),
        fails(MoodleErrorCode.invalidLogin),
      );
      expect(store.value, isNull);
    });

    test(
      'SSO sites ask for a security key before sending the password',
      () async {
        moodle.typeOfLogin = 2;
        await expectLater(
          service.signIn(
            siteUrl: moodle.url,
            username: 'student',
            password: 'sandbox24',
          ),
          fails(MoodleErrorCode.ssoRequired),
        );
        expect(moodle.requests, isNot(contains('/login/token.php')));
      },
    );

    test('mobile services turned off', () async {
      moodle.mobileService = 0;
      await expectLater(
        service.signIn(
          siteUrl: moodle.url,
          username: 'student',
          password: 'sandbox24',
        ),
        fails(MoodleErrorCode.servicesDisabled),
      );
    });

    test('not a Moodle site', () async {
      moodle.isMoodle = false;
      await expectLater(
        service.signIn(
          siteUrl: moodle.url,
          username: 'student',
          password: 'sandbox24',
        ),
        fails(MoodleErrorCode.siteNotFound),
      );
    });

    test('invalid address', () async {
      await expectLater(
        service.signIn(siteUrl: 'ftp://x', username: 'a', password: 'b'),
        fails(MoodleErrorCode.siteNotFound),
      );
    });

    test('offline', () async {
      final port = moodle.url.split(':').last;
      await moodle.close();
      await expectLater(
        service.signIn(
          siteUrl: 'http://localhost:$port',
          username: 'a',
          password: 'b',
        ),
        fails(MoodleErrorCode.network),
      );
    });

    test('unknown Moodle errors', () async {
      moodle.loginErrorCode = 'sitemaintenance';
      await expectLater(
        service.signIn(
          siteUrl: moodle.url,
          username: 'student',
          password: 'sandbox24',
        ),
        fails(MoodleErrorCode.unknown),
      );
    });
  });

  group('sign in with a security key', () {
    test('a valid key connects', () async {
      final c = await service.signInWithToken(
        siteUrl: moodle.url,
        token: ' ${moodle.token} ',
      );
      expect(c.userFullName, 'Sam Student');
      expect((await service.account())!.token, moodle.token);
    });

    test('an invalid or blank key is refused', () async {
      await expectLater(
        service.signInWithToken(
          siteUrl: moodle.url,
          token: 'wrong-key-0000000000000',
        ),
        fails(MoodleErrorCode.invalidLogin),
      );
      await expectLater(
        service.signInWithToken(siteUrl: moodle.url, token: '  '),
        fails(MoodleErrorCode.invalidLogin),
      );
      expect(store.value, isNull);
    });
  });

  group('connection', () {
    test('watchConnection emits the stored connection, then changes', () async {
      final events = <MoodleConnection?>[];
      final sub = service.watchConnection().listen(events.add);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await service.signInWithToken(siteUrl: moodle.url, token: moodle.token);
      await service.signOut();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sub.cancel();
      expect(events.map((c) => c?.userFullName), [null, 'Sam Student', null]);
      expect(store.value, isNull);
    });

    test('the connection survives a restart', () async {
      await service.signInWithToken(siteUrl: moodle.url, token: moodle.token);
      final restarted = MoodleAccountService(store: store);
      addTearDown(restarted.dispose);
      expect((await restarted.watchConnection().first)!.siteUrl, moodle.url);
      expect(restarted.isDemo, isFalse);
    });

    test('an unreadable stored value counts as signed out', () async {
      store.value = '{not json';
      expect(await service.watchConnection().first, isNull);
    });
  });

  group('client', () {
    test('course files: sections in order, hidden and external files skipped, token removed', () async {
      moodle.contents[2] = [
        {
          'section': 0,
          'modules': [moodle.resource(10, 'Syllabus.pdf')],
        },
        {
          'section': 1,
          'modules': [
            moodle.resource(11, 'Lecture 1.pdf', timeModified: 1700000123),
            moodle.resource(12, 'Hidden.pdf', visible: false),
            {
              'id': 13,
              'modname': 'url',
              'contents': [
                {
                  'type': 'url',
                  'filename': 'x',
                  'fileurl': 'https://example.com',
                },
              ],
            },
            {
              'id': 14,
              'modname': 'resource',
              'contents': [
                {
                  'type': 'file',
                  'filename': 'Ext.pdf',
                  'fileurl':
                      '${moodle.url}/webservice/pluginfile.php/14/a/Ext.pdf?token=secret&forcedownload=1',
                  'isexternalfile': false,
                  'filesize': 3,
                  'timemodified': 1,
                },
              ],
            },
          ],
        },
      ];
      final client = MoodleClient(moodle.url);
      final files = await client.courseFiles(moodle.token, 2);
      expect(files.map((f) => f.fileName), [
        'Syllabus.pdf',
        'Lecture 1.pdf',
        'Ext.pdf',
      ]);
      expect(files[1].section, 1);
      expect(files[1].moduleId, 11);
      expect(files[1].modified, DateTime.utc(2023, 11, 14, 22, 15, 23));
      expect(files[1].mimeType, 'application/pdf');
      expect(files[2].fileUrl, isNot(contains('secret')));
      expect(files[2].fileUrl, contains('forcedownload=1'));
    });

    test('courses: HTML entities decoded', () async {
      final courses = await MoodleClient(moodle.url).courses(moodle.token, 4);
      expect(courses.single.fullName, 'Algorithms & Data');
      expect(courses.single.shortName, 'ALG');
    });

    test(
      'download writes the file with the token; errors leave nothing behind',
      () async {
        moodle.contents[2] = [
          {
            'section': 1,
            'modules': [moodle.resource(11, 'L1.pdf')],
          },
        ];
        final client = MoodleClient(moodle.url);
        final file = (await client.courseFiles(moodle.token, 2)).single;
        final dir = Directory.systemTemp.createTempSync('moodle_dl');
        addTearDown(() => dir.deleteSync(recursive: true));
        final target = File('${dir.path}${Platform.pathSeparator}L1.pdf');

        await client.download(moodle.token, file.fileUrl, target);
        expect(target.readAsStringSync(), 'content of L1.pdf');
        expect(moodle.downloads.single.queryParameters['token'], moodle.token);

        final bad = File('${dir.path}${Platform.pathSeparator}bad.pdf');
        await expectLater(
          client.download('wrong', file.fileUrl, bad),
          throwsA(
            isA<MoodleException>().having(
              (e) => e.code,
              'code',
              MoodleErrorCode.invalidLogin,
            ),
          ),
        );
        expect(
          dir.listSync().map((e) => e.path.split(Platform.pathSeparator).last),
          ['L1.pdf'],
        );
      },
    );

    test('an unknown web service function is an error, not a crash', () async {
      final client = MoodleClient(moodle.url);
      moodle.courses = [];
      expect(await client.courses(moodle.token, 99), isEmpty);
    });
  });
}
