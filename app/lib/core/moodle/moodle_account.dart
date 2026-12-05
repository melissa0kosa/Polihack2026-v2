import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../features/sources/data/moodle_auth.dart';
import '../../features/sources/data/moodle_url.dart';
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

/// Signs in to Moodle (issue #16) and keeps only the token, in [MoodleTokenStore].
class MoodleAccountService implements MoodleAuthService {
  MoodleAccountService({
    MoodleTokenStore store = const SecureMoodleTokenStore(),
    MoodleClient Function(String siteUrl)? client,
  }) : _store = store, // ignore: prefer_initializing_formals
       _client = client ?? MoodleClient.new;

  final MoodleTokenStore _store;
  final MoodleClient Function(String siteUrl) _client;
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
    return _connect(client, token);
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

  @override
  Future<void> signOut() async {
    _account = null;
    _loaded = Future.value();
    try {
      await _store.delete();
    } catch (e) {
      debugPrint('Moodle: could not delete the token: $e');
    }
    _notify();
  }

  Future<void> dispose() => _changes.close();

  // ---------------------------------------------------------------------------

  Future<MoodleConnection> _connect(MoodleClient client, String token) async {
    final info = await client.siteInfo(token);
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

  void _notify() {
    if (!_changes.isClosed) _changes.add(_account?.connection);
  }
}

/// Where the token is kept; tests override it with [InMemoryMoodleTokenStore].
final moodleTokenStoreProvider = Provider<MoodleTokenStore>(
  (ref) => const SecureMoodleTokenStore(),
);

final moodleAccountServiceProvider = Provider<MoodleAccountService>((ref) {
  final service = MoodleAccountService(
    store: ref.watch(moodleTokenStoreProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});
