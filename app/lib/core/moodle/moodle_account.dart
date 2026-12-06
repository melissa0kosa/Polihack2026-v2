import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../features/sources/data/moodle_auth.dart';
import '../../features/sources/data/moodle_url.dart';
import '../sync/sync_providers.dart';
import 'moodle_client.dart';

/// Where the Moodle token is kept. Never the password.
abstract interface class MoodleTokenStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

/// The OS credential store: Windows Credential Manager, macOS Keychain, Android Keystore.
class SecureMoodleTokenStore implements MoodleTokenStore {
  const SecureMoodleTokenStore([this._storage = const FlutterSecureStorage()]);

  static const _key = 'moodle_connection';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> delete() => _storage.delete(key: _key);
}

class InMemoryMoodleTokenStore implements MoodleTokenStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> delete() async => value = null;
}

/// The signed-in Moodle account: what the Sources screen shows plus the token for syncing.
class MoodleAccount {
  const MoodleAccount({
    required this.siteUrl,
    required this.token,
    required this.userId,
    this.siteName,
    this.userFullName,
  });

  factory MoodleAccount.fromJson(Map<String, Object?> json) => MoodleAccount(
    siteUrl: json['site_url']! as String,
    token: json['token']! as String,
    userId: (json['user_id']! as num).toInt(),
    siteName: json['site_name'] as String?,
    userFullName: json['user_full_name'] as String?,
  );

  final String siteUrl;
  final String token;
  final int userId;
  final String? siteName;
  final String? userFullName;

  MoodleConnection get connection => MoodleConnection(
    siteUrl: siteUrl,
    siteName: siteName,
    userFullName: userFullName,
  );

  Map<String, Object?> toJson() => {
    'site_url': siteUrl,
    'token': token,
    'user_id': userId,
    'site_name': siteName,
    'user_full_name': userFullName,
  };
}

/// The Moodle identity stored on the Sparq account (contracts §2.18): never the token.
class MoodleIdentity {
  const MoodleIdentity({
    required this.siteUrl,
    required this.moodleUserId,
    required this.username,
    this.siteName,
    this.fullName,
  });

  final String siteUrl;
  final int moodleUserId;
  final String username;
  final String? siteName;
  final String? fullName;
}

/// Thrown by [MoodleAccountLinker] when the account can't be linked right now (no Sparq
/// session, offline, server error): the link is retried later.
class MoodleLinkUnavailable implements Exception {
  const MoodleLinkUnavailable([this.cause]);

  final Object? cause;

  @override
  String toString() => 'MoodleLinkUnavailable($cause)';
}

/// Links the Moodle account to the signed-in Sparq account on the server (contracts §2.18).
abstract interface class MoodleAccountLinker {
  /// Throws [MoodleException] with [MoodleErrorCode.accountTaken] when another Sparq account
  /// has it, or [MoodleLinkUnavailable] when it can't be done now.
  Future<void> link(MoodleIdentity identity);

  /// Removes the link. Throws [MoodleLinkUnavailable] when it can't be done now.
  Future<void> unlink();
}

/// [MoodleAccountLinker] with the Supabase functions `link_moodle_account` and
/// `unlink_moodle_account`.
class SupabaseMoodleAccountLinker implements MoodleAccountLinker {
  SupabaseMoodleAccountLinker(this._call, {required this.signedIn});

  /// Calls a database function with its parameters.
  final Future<Object?> Function(String function, Map<String, Object?> params)
  _call;

  /// True while a Sparq user is signed in.
  final bool Function() signedIn;

  @override
  Future<void> link(MoodleIdentity identity) => _run('link_moodle_account', {
    'site_url': identity.siteUrl,
    'site_name': identity.siteName,
    'moodle_user_id': identity.moodleUserId,
    'username': identity.username,
    'full_name': identity.fullName,
  });

  @override
  Future<void> unlink() => _run('unlink_moodle_account', const {});

  Future<void> _run(String function, Map<String, Object?> params) async {
    if (!signedIn()) throw const MoodleLinkUnavailable('signed out');
    try {
      await _call(function, params);
    } catch (e) {
      if (e.toString().contains('moodle_account_taken')) {
        throw const MoodleException(MoodleErrorCode.accountTaken);
      }
      throw MoodleLinkUnavailable(e);
    }
  }
}

/// Whether this device's Moodle account is linked to the Sparq account (contracts §2.18).
enum MoodleLinkState {
  /// No Moodle account on this device, or not checked yet.
  none,

  /// Linked during this run of the app.
  linked,

  /// Not linked yet (no Sparq session, offline, local-only build): retried before the next
  /// Moodle sync.
  pending,

  /// Another Sparq account has this Moodle account: Moodle sync is paused until the user
  /// disconnects Moodle here.
  taken,
}

/// Signs in to Moodle (issue #16) and keeps only the token, in [MoodleTokenStore].
class MoodleAccountService implements MoodleAuthService {
  MoodleAccountService({
    MoodleTokenStore store = const SecureMoodleTokenStore(),
    MoodleClient Function(String siteUrl)? client,
    this.linker,
  }) : _store = store, // ignore: prefer_initializing_formals
       _client = client ?? MoodleClient.new;

  final MoodleTokenStore _store;
  final MoodleClient Function(String siteUrl) _client;

  /// Links the account to the Sparq account; null in a build without Supabase.
  final MoodleAccountLinker? linker;
  MoodleLinkState _linkState = MoodleLinkState.none;
  final _linkStates = StreamController<MoodleLinkState>.broadcast();

  /// Whether the connected account is linked to the Sparq account (contracts §2.18).
  MoodleLinkState get linkState => _linkState;

  /// Emits every change of [linkState].
  Stream<MoodleLinkState> get linkStates => _linkStates.stream;
  final _changes = StreamController<MoodleConnection?>.broadcast();
  MoodleAccount? _account;
  Future<void>? _loaded;

  @override
  bool get isDemo => false;

  /// The signed-in account (with its token), or null.
  Future<MoodleAccount?> account() async {
    await (_loaded ??= _load());
    return _account;
  }

  /// Emits the new connection (or null) after every sign-in and sign-out.
  Stream<MoodleConnection?> get changes => _changes.stream;

  @override
  Stream<MoodleConnection?> watchConnection() {
    StreamSubscription<MoodleConnection?>? sub;
    late final StreamController<MoodleConnection?> controller;
    controller = StreamController(
      onListen: () async {
        final current = (await account())?.connection;
        if (controller.isClosed) return;
        controller.add(current);
        sub = _changes.stream.listen(controller.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<MoodleConnection> signIn({
    required String siteUrl,
    required String username,
    required String password,
  }) => _guard(() async {
    final client = _client(_site(siteUrl));
    final config = await client.publicConfig();
    if (!config.mobileServiceEnabled) {
      throw const MoodleException(MoodleErrorCode.servicesDisabled);
    }
    if (config.usesSso) {
      throw const MoodleException(MoodleErrorCode.ssoRequired);
    }
    final token = await client.login(username.trim(), password);
    return _connect(client, token, username: username.trim());
  });

  @override
  Future<MoodleConnection> signInWithToken({
    required String siteUrl,
    required String token,
  }) => _guard(() async {
    final key = token.trim();
    if (key.isEmpty || key.contains(RegExp(r'\s'))) {
      throw const MoodleException(MoodleErrorCode.invalidLogin);
    }
    return _connect(_client(_site(siteUrl)), key);
  });

  /// Disconnects Moodle on this device. With [unlink] (the default, for "Disconnect" on the
  /// Sources screen) the link on the Sparq account is removed too (contracts §2.18). Signing
  /// out of Sparq passes false: the account stays linked.
  @override
  Future<void> signOut({bool unlink = true}) async {
    _account = null;
    _loaded = Future.value();
    try {
      await _store.delete();
    } catch (e) {
      debugPrint('Moodle: could not delete the token: $e');
    }
    _setLinkState(MoodleLinkState.none);
    _notify();
    if (unlink && linker != null) {
      try {
        await linker!.unlink();
      } catch (e) {
        // The other devices' next start links the account again anyway.
        debugPrint('Moodle: could not unlink the account: $e');
      }
    }
  }

  /// Makes sure the connected account is linked to the Sparq account (contracts §2.18):
  /// once per run of the app, and again while it is pending. Returns false only when another
  /// Sparq account has it ([MoodleLinkState.taken]); Moodle sync then pauses. Never throws.
  Future<bool> ensureLinked() async {
    final account = await this.account();
    if (account == null) {
      _setLinkState(MoodleLinkState.none);
      return true;
    }
    if (_linkState == MoodleLinkState.linked) return true;
    if (_linkState == MoodleLinkState.taken) return false;
    if (linker == null) {
      _setLinkState(MoodleLinkState.pending);
      return true;
    }
    try {
      final info = await _client(account.siteUrl).siteInfo(account.token);
      if (!identical(account, _account)) return true; // disconnected meanwhile
      await _link(account.siteUrl, info, typedUsername: null);
    } on MoodleException catch (e) {
      if (e.code == MoodleErrorCode.accountTaken) {
        _setLinkState(MoodleLinkState.taken);
        return false;
      }
      debugPrint('Moodle: link later ($e)');
      _setLinkState(MoodleLinkState.pending);
    } catch (e) {
      debugPrint('Moodle: link later ($e)');
      _setLinkState(MoodleLinkState.pending);
    }
    return _linkState != MoodleLinkState.taken;
  }

  Future<void> dispose() async {
    await _changes.close();
    await _linkStates.close();
  }

  // ---------------------------------------------------------------------------

  Future<MoodleConnection> _connect(
    MoodleClient client,
    String token, {
    String? username,
  }) async {
    final info = await client.siteInfo(token);
    // Before the token is stored: a Moodle account that belongs to another Sparq account is
    // refused here (contracts §2.18). Any other failure only delays the link.
    try {
      await _link(client.siteUrl, info, typedUsername: username);
    } on MoodleLinkUnavailable catch (e) {
      debugPrint('Moodle: link later ($e)');
      _setLinkState(MoodleLinkState.pending);
    }
    final account = MoodleAccount(
      siteUrl: client.siteUrl,
      token: token,
      userId: info.userId,
      siteName: info.siteName,
      userFullName: info.userFullName,
    );
    await _store.write(jsonEncode(account.toJson()));
    _account = account;
    _loaded = Future.value();
    _notify();
    return account.connection;
  }

  Future<void> _load() async {
    try {
      final raw = await _store.read();
      if (raw != null) {
        _account = MoodleAccount.fromJson(
          (jsonDecode(raw) as Map).cast<String, Object?>(),
        );
      }
    } catch (e) {
      debugPrint('Moodle: stored connection unreadable, signing out: $e');
      _account = null;
    }
  }

  static String _site(String input) {
    final site = normalizeMoodleUrl(input);
    if (site == null) throw const MoodleException(MoodleErrorCode.siteNotFound);
    return site;
  }

  /// Turns every failure into the [MoodleAuthException] the screen expects.
  static Future<T> _guard<T>(Future<T> Function() work) async {
    try {
      return await work();
    } on MoodleException catch (e) {
      debugPrint('Moodle: $e');
      throw MoodleAuthException(e.code);
    } on MoodleAuthException {
      rethrow;
    } catch (e) {
      debugPrint('Moodle: $e');
      throw const MoodleAuthException(MoodleErrorCode.unknown);
    }
  }

  /// Links [info]'s account and sets [linkState] to linked. Throws [MoodleException]
  /// (accountTaken) or [MoodleLinkUnavailable] without changing [linkState], so a refused
  /// sign-in doesn't pause the account already connected.
  Future<void> _link(
    String siteUrl,
    MoodleSiteInfo info, {
    required String? typedUsername,
  }) async {
    final linker = this.linker;
    if (linker == null) {
      _setLinkState(MoodleLinkState.pending);
      return;
    }
    final username = info.username ?? typedUsername;
    if (username == null || username.trim().isEmpty) {
      throw const MoodleLinkUnavailable('no username from Moodle');
    }
    await linker.link(
      MoodleIdentity(
        siteUrl: siteUrl,
        moodleUserId: info.userId,
        username: username.trim(),
        siteName: info.siteName,
        fullName: info.userFullName,
      ),
    );
    _setLinkState(MoodleLinkState.linked);
  }

  void _setLinkState(MoodleLinkState state) {
    if (_linkState == state) return;
    _linkState = state;
    if (!_linkStates.isClosed) _linkStates.add(state);
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(_account?.connection);
  }
}

/// Where the token is kept; tests override it with [InMemoryMoodleTokenStore].
final moodleTokenStoreProvider = Provider<MoodleTokenStore>(
  (ref) => const SecureMoodleTokenStore(),
);

/// Links the Moodle account to the Sparq account; null without Supabase (local-only build).
final moodleAccountLinkerProvider = Provider<MoodleAccountLinker?>((ref) {
  final client = ref.watch(supabaseClientProvider);
  if (client == null) return null;
  return SupabaseMoodleAccountLinker(
    (function, params) => client
        .rpc<Object?>(function, params: params)
        .timeout(const Duration(seconds: 20)),
    signedIn: () => client.auth.currentSession != null,
  );
});

final moodleAccountServiceProvider = Provider<MoodleAccountService>((ref) {
  final service = MoodleAccountService(
    store: ref.watch(moodleTokenStoreProvider),
    linker: ref.watch(moodleAccountLinkerProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});
