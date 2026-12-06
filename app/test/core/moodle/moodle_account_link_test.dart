import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/moodle/moodle_account.dart';
import 'package:study_app/core/moodle/moodle_client.dart';
import 'package:study_app/features/sources/data/moodle_auth.dart';

import 'fake_linker.dart';
import 'fake_moodle.dart';

/// Records when the token is written, to check the order against the link.
class RecordingStore extends InMemoryMoodleTokenStore {
  RecordingStore(this.calls);

  final List<String> calls;

  @override
  Future<void> write(String value) async {
    calls.add('store');
    await super.write(value);
  }
}

const _taken = MoodleException(MoodleErrorCode.accountTaken);

void main() {
  late FakeMoodle moodle;
  late FakeLinker linker;
  late RecordingStore store;
  late MoodleAccountService service;

  setUp(() async {
    moodle = await FakeMoodle.start();
    linker = FakeLinker();
    store = RecordingStore(linker.calls);
    service = MoodleAccountService(store: store, linker: linker);
  });
  tearDown(() async {
    await service.dispose();
    await moodle.close();
  });

  Future<MoodleConnection> signIn() => service.signIn(
    siteUrl: '${moodle.url}/login/index.php',
    username: ' student ',
    password: 'sandbox24',
  );

  group('signing in to Moodle', () {
    test(
      'links the identity, before the token is stored, never the token',
      () async {
        await signIn();

        expect(linker.calls, ['link', 'store']);
        final identity = linker.linked.single;
        expect(identity.siteUrl, moodle.url);
        expect(identity.moodleUserId, 4);
        expect(identity.username, 'student');
        expect(identity.siteName, 'Fake Moodle');
        expect(identity.fullName, 'Sam Student');
        expect(service.linkState, MoodleLinkState.linked);
      },
    );

    test('a site without username in site info uses the typed one', () async {
      moodle.siteInfoHasUsername = false;
      await signIn();
      expect(linker.linked.single.username, 'student');
    });

    test(
      'with a security key and no username anywhere, the link waits',
      () async {
        moodle.siteInfoHasUsername = false;
        await service.signInWithToken(siteUrl: moodle.url, token: moodle.token);
        expect(linker.linked, isEmpty);
        expect(await service.account(), isNotNull, reason: 'still connected');
        expect(service.linkState, MoodleLinkState.pending);
      },
    );

    test(
      'an account of another Sparq user is refused and nothing is stored',
      () async {
        linker.failWith = _taken;
        await expectLater(
          signIn(),
          throwsA(
            isA<MoodleAuthException>().having(
              (e) => e.code,
              'code',
              MoodleErrorCode.accountTaken,
            ),
          ),
        );
        expect(store.value, isNull);
        expect(await service.account(), isNull);
        expect(service.linkState, MoodleLinkState.none);
      },
    );

    test(
      'a refused sign-in keeps the account already connected working',
      () async {
        await signIn();
        linker.failWith = _taken;
        await expectLater(
          service.signInWithToken(siteUrl: moodle.url, token: moodle.token),
          throwsA(isA<MoodleAuthException>()),
        );
        expect(await service.account(), isNotNull);
        expect(service.linkState, MoodleLinkState.linked);
        expect(await service.ensureLinked(), isTrue);
      },
    );

    test(
      'offline or signed out of Sparq: the sign-in works and the link waits',
      () async {
        linker.failWith = const MoodleLinkUnavailable('signed out');
        await signIn();
        expect(await service.account(), isNotNull);
        expect(service.linkState, MoodleLinkState.pending);

        linker.failWith = null;
        expect(await service.ensureLinked(), isTrue);
        expect(service.linkState, MoodleLinkState.linked);
        expect(linker.linked.single.username, 'student');
      },
    );
  });

  group('ensureLinked', () {
    test('nothing to do without a Moodle account', () async {
      expect(await service.ensureLinked(), isTrue);
      expect(linker.calls, isEmpty);
      expect(service.linkState, MoodleLinkState.none);
    });

    test('a connection from before v12 is linked on the next start', () async {
      await signIn();
      // A new run of the app: same stored token, link not known yet.
      final later = MoodleAccountService(store: store, linker: linker);
      addTearDown(later.dispose);
      linker.linked.clear();

      expect(await later.ensureLinked(), isTrue);
      expect(linker.linked.single.moodleUserId, 4);
      expect(later.linkState, MoodleLinkState.linked);

      // Linked once per run: no more calls.
      await later.ensureLinked();
      expect(linker.linked, hasLength(1));
    });

    test('taken by another Sparq account: false, and stays so', () async {
      linker.failWith = const MoodleLinkUnavailable('offline');
      await signIn();
      linker.failWith = _taken;

      final states = <MoodleLinkState>[];
      final sub = service.linkStates.listen(states.add);
      addTearDown(sub.cancel);

      expect(await service.ensureLinked(), isFalse);
      expect(service.linkState, MoodleLinkState.taken);
      linker.calls.clear();
      expect(await service.ensureLinked(), isFalse);
      expect(linker.calls, isEmpty, reason: 'not asked again in this run');
      await Future<void>.delayed(Duration.zero);
      expect(states, [MoodleLinkState.taken]);
    });

    test(
      'without Supabase (local-only build) it stays pending and never blocks',
      () async {
        final local = MoodleAccountService(store: store);
        addTearDown(local.dispose);
        await local.signIn(
          siteUrl: moodle.url,
          username: 'student',
          password: 'sandbox24',
        );
        expect(await local.ensureLinked(), isTrue);
        expect(local.linkState, MoodleLinkState.pending);
      },
    );

    test('Moodle unreachable: pending, sync not blocked', () async {
      await signIn();
      final later = MoodleAccountService(store: store, linker: linker);
      addTearDown(later.dispose);
      await moodle.close();
      expect(await later.ensureLinked(), isTrue);
      expect(later.linkState, MoodleLinkState.pending);
    });
  });

  group('disconnecting', () {
    test('Disconnect on Sources removes the link', () async {
      await signIn();
      await service.signOut();
      expect(linker.unlinks, 1);
      expect(store.value, isNull);
      expect(service.linkState, MoodleLinkState.none);
    });

    test('signing out of Sparq keeps the Moodle account linked', () async {
      await signIn();
      await service.signOut(unlink: false);
      expect(linker.unlinks, 0);
      expect(store.value, isNull);
    });

    test('a failed unlink still disconnects', () async {
      await signIn();
      linker.failWith = const MoodleLinkUnavailable('offline');
      await service.signOut();
      expect(store.value, isNull);
      expect(await service.account(), isNull);
    });
  });

  group('SupabaseMoodleAccountLinker', () {
    late List<(String, Map<String, Object?>)> rpcs;
    late Object? rpcError;
    late bool signedIn;
    late SupabaseMoodleAccountLinker supabase;

    setUp(() {
      rpcs = [];
      rpcError = null;
      signedIn = true;
      supabase = SupabaseMoodleAccountLinker((function, params) async {
        rpcs.add((function, params));
        if (rpcError != null) throw rpcError!;
        return null;
      }, signedIn: () => signedIn);
    });

    const identity = MoodleIdentity(
      siteUrl: 'https://moodle.example.edu',
      moodleUserId: 42,
      username: 'alice',
      siteName: 'Example',
      fullName: 'Alice A',
    );

    test('calls link_moodle_account with the identity only', () async {
      await supabase.link(identity);
      expect(rpcs.single.$1, 'link_moodle_account');
      expect(rpcs.single.$2, {
        'site_url': 'https://moodle.example.edu',
        'site_name': 'Example',
        'moodle_user_id': 42,
        'username': 'alice',
        'full_name': 'Alice A',
      });
    });

    test('calls unlink_moodle_account', () async {
      await supabase.unlink();
      expect(rpcs.single.$1, 'unlink_moodle_account');
    });

    test('signed out of Sparq: unavailable, nothing sent', () async {
      signedIn = false;
      await expectLater(
        supabase.link(identity),
        throwsA(isA<MoodleLinkUnavailable>()),
      );
      expect(rpcs, isEmpty);
    });

    test('moodle_account_taken from the server becomes accountTaken', () async {
      rpcError = Exception(
        'PostgrestException(message: moodle_account_taken, code: 23505)',
      );
      await expectLater(
        supabase.link(identity),
        throwsA(
          isA<MoodleException>().having(
            (e) => e.code,
            'code',
            MoodleErrorCode.accountTaken,
          ),
        ),
      );
    });

    test('any other error means try again later', () async {
      rpcError = Exception('SocketException: failed host lookup');
      await expectLater(
        supabase.link(identity),
        throwsA(isA<MoodleLinkUnavailable>()),
      );
    });
  });
}
