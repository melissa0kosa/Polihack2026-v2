import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/updates/update_checker.dart';

/// A fake GitHub: each request is answered by [handler].
class FakeGitHub implements HttpClientAdapter {
  FakeGitHub(this.handler);

  FutureOr<ResponseBody> Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

Map<String, Object?> release(String tag, {bool installer = true}) => {
  'tag_name': tag,
  'html_url':
      'https://github.com/melissa0kosa/Polihack2026-v2/releases/tag/$tag',
  'assets': [
    {
      'name': 'checksums.txt',
      'browser_download_url': 'https://example.test/checksums.txt',
    },
    if (installer)
      {
        'name': 'Sparq-Setup-${tag.substring(1)}.exe',
        'browser_download_url':
            'https://github.com/melissa0kosa/Polihack2026-v2/releases/download/$tag/Sparq-Setup-${tag.substring(1)}.exe',
      },
  ],
};

void main() {
  late Directory dir;
  late FakeGitHub github;
  var now = DateTime.utc(2026, 12, 10, 9);
  var running = '0.1.0';

  UpdateChecker checker({bool supported = true}) => UpdateChecker(
    dio: Dio()..httpClientAdapter = github,
    currentVersion: () async => running,
    directory: () async => dir,
    clock: () => now,
    supported: supported,
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('update_check_test');
    github = FakeGitHub((_) => json(release('v0.1.1')));
    now = DateTime.utc(2026, 12, 10, 9);
    running = '0.1.0';
  });
  tearDown(() => dir.delete(recursive: true));

  group('AppVersion', () {
    test('parses tags and build names, compares number by number', () {
      expect(AppVersion.tryParse('v0.1.10'), const AppVersion(0, 1, 10));
      expect(AppVersion.tryParse('1.2'), const AppVersion(1, 2, 0));
      expect(AppVersion.tryParse('1.2.3+4'), const AppVersion(1, 2, 3));
      expect(AppVersion.tryParse(' V2.0.0-beta '), const AppVersion(2, 0, 0));
      expect(AppVersion.tryParse('latest'), isNull);
      expect(AppVersion.tryParse(null), isNull);
      expect(
        AppVersion.tryParse('0.1.10')! > AppVersion.tryParse('0.1.9')!,
        isTrue,
        reason: 'not compared as text',
      );
    });
  });

  test(
    'a newer release: the installer link, from the latest-release API',
    () async {
      final update = await checker().check();
      expect(update, isNotNull);
      expect(update!.version, const AppVersion(0, 1, 1));
      expect(update.downloadUrl, endsWith('/v0.1.1/Sparq-Setup-0.1.1.exe'));
      expect(github.requests.single.uri.toString(), UpdateChecker.releasesUrl);
    },
  );

  test('same or older release: nothing', () async {
    github.handler = (_) => json(release('v0.1.0'));
    expect(await checker().check(), isNull);

    now = now.add(const Duration(days: 2));
    running = '0.2.0';
    github.handler = (_) => json(release('v0.1.5'));
    expect(await checker().check(), isNull);
  });

  test('no installer asset: the release page instead', () async {
    github.handler = (_) => json(release('v0.2.0', installer: false));
    final update = await checker().check();
    expect(
      update!.downloadUrl,
      'https://github.com/melissa0kosa/Polihack2026-v2/releases/tag/v0.2.0',
    );
  });

  test(
    'asks GitHub at most once a day, but still answers every start',
    () async {
      expect(await checker().check(), isNotNull);
      now = now.add(const Duration(hours: 23));
      expect(
        await checker().check(),
        isNotNull,
        reason: 'from the stored check',
      );
      expect(github.requests, hasLength(1));

      now = now.add(const Duration(hours: 1));
      github.handler = (_) => json(release('v0.1.2'));
      expect((await checker().check())!.version, const AppVersion(0, 1, 2));
      expect(github.requests, hasLength(2));
    },
  );

  test('a clock set back asks again instead of waiting', () async {
    await checker().check();
    now = now.subtract(const Duration(days: 3));
    await checker().check();
    expect(github.requests, hasLength(2));
  });

  test('"Not now" hides that version until a newer one is out', () async {
    final c = checker();
    await c.skip((await c.check())!);
    expect(await c.check(), isNull);

    now = now.add(const Duration(days: 1));
    github.handler = (_) => json(release('v0.1.2'));
    expect((await c.check())!.version, const AppVersion(0, 1, 2));
  });

  test('updating the app clears the banner without a skip', () async {
    await checker().check();
    running = '0.1.1';
    expect(await checker().check(), isNull);
  });

  group('errors mean "no update", never an exception', () {
    for (final (name, handler)
        in <(String, FutureOr<ResponseBody> Function(RequestOptions))>[
          (
            'offline',
            (o) => throw DioException.connectionError(
              requestOptions: o,
              reason: 'offline',
            ),
          ),
          (
            'rate limited',
            (_) => json({'message': 'API rate limit exceeded'}, 403),
          ),
          ('no release yet', (_) => json({'message': 'Not Found'}, 404)),
          ('unexpected JSON', (_) => json(['not', 'a', 'release'])),
          ('tag is not a version', (_) => json(release('vNext'))),
          (
            'not an https link',
            (_) => json({
              'tag_name': 'v9.0.0',
              'html_url': 'http://x.test',
              'assets': [],
            }),
          ),
        ]) {
      test(name, () async {
        github.handler = handler;
        expect(await checker().check(), isNull);
      });
    }

    test(
      'a failed request is retried at the next start, not a day later',
      () async {
        github.handler = (_) => json({'message': 'Not Found'}, 404);
        await checker().check();
        github.handler = (_) => json(release('v0.1.1'));
        expect(await checker().check(), isNotNull);
        expect(github.requests, hasLength(2));
      },
    );

    test('a stored update still shows while GitHub is unreachable', () async {
      await checker().check();
      now = now.add(const Duration(days: 2));
      github.handler = (o) => throw DioException.connectionError(
        requestOptions: o,
        reason: 'offline',
      );
      expect((await checker().check())!.version, const AppVersion(0, 1, 1));
    });

    test('unreadable stored state starts over', () async {
      await File('${dir.path}/update_check.json').writeAsString('{oops');
      expect(await checker().check(), isNotNull);
    });

    test('an unreadable running version shows nothing', () async {
      running = '';
      expect(await checker().check(), isNull);
    });
  });

  test('debug builds and tests never ask by default', () {
    expect(UpdateChecker.defaultSupported, isFalse);
  });

  test('not on Windows: never asks', () async {
    expect(await checker(supported: false).check(), isNull);
    expect(github.requests, isEmpty);
  });

  test(
    'availableUpdateProvider: the update, then null after Not now',
    () async {
      final container = ProviderContainer(
        overrides: [updateCheckerProvider.overrideWithValue(checker())],
      );
      addTearDown(container.dispose);
      final update = await container.read(availableUpdateProvider.future);
      expect(update!.version, const AppVersion(0, 1, 1));

      await container.read(availableUpdateProvider.notifier).skip();
      expect(container.read(availableUpdateProvider).value, isNull);

      container.invalidate(availableUpdateProvider);
      expect(await container.read(availableUpdateProvider.future), isNull);
    },
  );
}
