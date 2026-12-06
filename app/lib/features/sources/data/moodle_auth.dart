import 'dart:async';

/// A signed-in Moodle site. Only the token is kept by the service (#16),
/// never the password.
class MoodleConnection {
  const MoodleConnection({
    required this.siteUrl,
    this.siteName,
    this.userFullName,
  });

  final String siteUrl;
  final String? siteName;
  final String? userFullName;
}

/// Why signing in failed.
enum MoodleErrorCode {
  /// Wrong username or password, or an invalid key.
  invalidLogin,

  /// The site uses single sign-on (university login page); the user has to
  /// paste their security key instead.
  ssoRequired,

  /// No Moodle at this address.
  siteNotFound,

  /// Moodle is there but the mobile web services are turned off.
  servicesDisabled,

  /// No connection.
  network,

  /// This Moodle account is already linked to another Sparq account (contracts §2.18).
  accountTaken,
  unknown,
}

class MoodleAuthException implements Exception {
  const MoodleAuthException(this.code);

  final MoodleErrorCode code;

  @override
  String toString() => 'MoodleAuthException($code)';
}

/// The Moodle connector seen from the Sources screen. The Moodle client
/// (#16) implements this with `/login/token.php?service=moodle_mobile_app`.
abstract interface class MoodleAuthService {
  /// Emits the current connection (or null) now and after every change.
  Stream<MoodleConnection?> watchConnection();

  /// Throws [MoodleAuthException]. The password must not be stored.
  Future<MoodleConnection> signIn({
    required String siteUrl,
    required String username,
    required String password,
  });

  /// Signs in with a security key copied from the Moodle site, for sites
  /// with single sign-on. Throws [MoodleAuthException].
  Future<MoodleConnection> signInWithToken({
    required String siteUrl,
    required String token,
  });

  Future<void> signOut();

  /// True while this is a stand-in that does not talk to Moodle.
  bool get isDemo;
}

/// Stand-in until #16. Accepts username `demo` / password `demo`, or any
/// key of 20+ characters; a site address containing `sso` asks for a key.
class FakeMoodleAuthService implements MoodleAuthService {
  FakeMoodleAuthService({this.delay = const Duration(milliseconds: 600)});

  final Duration delay;
  MoodleConnection? _connection;
  final _changes = StreamController<void>.broadcast();

  @override
  bool get isDemo => true;

  @override
  Stream<MoodleConnection?> watchConnection() {
    StreamSubscription<void>? sub;
    late final StreamController<MoodleConnection?> controller;
    controller = StreamController(
      onListen: () {
        controller.add(_connection);
        sub = _changes.stream.listen((_) => controller.add(_connection));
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
  }) async {
    await Future<void>.delayed(delay);
    _checkSite(siteUrl);
    if (siteUrl.contains('sso')) {
      throw const MoodleAuthException(MoodleErrorCode.ssoRequired);
    }
    if (username != 'demo' || password != 'demo') {
      throw const MoodleAuthException(MoodleErrorCode.invalidLogin);
    }
    return _connect(siteUrl, 'Demo Student');
  }

  @override
  Future<MoodleConnection> signInWithToken({
    required String siteUrl,
    required String token,
  }) async {
    await Future<void>.delayed(delay);
    _checkSite(siteUrl);
    if (token.length < 20) {
      throw const MoodleAuthException(MoodleErrorCode.invalidLogin);
    }
    return _connect(siteUrl, 'Demo Student');
  }

  void _checkSite(String siteUrl) {
    if (siteUrl.contains('offline')) {
      throw const MoodleAuthException(MoodleErrorCode.network);
    }
    if (siteUrl.contains('notmoodle')) {
      throw const MoodleAuthException(MoodleErrorCode.siteNotFound);
    }
  }

  MoodleConnection _connect(String siteUrl, String name) {
    final host = Uri.tryParse(siteUrl)?.host ?? siteUrl;
    _connection = MoodleConnection(
      siteUrl: siteUrl,
      siteName: host,
      userFullName: name,
    );
    _changes.add(null);
    return _connection!;
  }

  @override
  Future<void> signOut() async {
    _connection = null;
    _changes.add(null);
  }

  Future<void> dispose() => _changes.close();
}
