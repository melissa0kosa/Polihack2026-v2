import 'moodle_auth.dart';

/// Turns what the user typed into a Moodle site address:
/// adds `https://` when no scheme is given, drops the query, fragment,
/// trailing slashes and a trailing `/login/index.php`.
///
/// Returns null when it is not a usable http(s) address.
String? normalizeMoodleUrl(String input) {
  var text = input.trim();
  if (text.isEmpty) return null;
  if (!text.contains('://')) text = 'https://$text';

  final uri = Uri.tryParse(text);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      (!uri.host.contains('.') && uri.host != 'localhost') ||
      uri.host.contains(' ')) {
    return null;
  }

  String trimSlashes(String p) {
    while (p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  var path = trimSlashes(uri.path);
  for (final suffix in ['/login/index.php', '/my', '/index.php']) {
    if (path.endsWith(suffix)) {
      path = path.substring(0, path.length - suffix.length);
    }
  }
  path = trimSlashes(path);
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: path,
  ).toString();
}

/// User-facing text for a sign-in error.
String moodleErrorMessage(MoodleErrorCode code) => switch (code) {
  MoodleErrorCode.invalidLogin => 'Wrong username, password or key.',
  MoodleErrorCode.ssoRequired =>
    'This Moodle uses your university login. Sign in with a security key '
        'instead (Moodle → Profile → Security keys).',
  MoodleErrorCode.siteNotFound => 'No Moodle site found at this address.',
  MoodleErrorCode.servicesDisabled =>
    'This Moodle does not allow app access. Ask your university to enable '
        'the Moodle mobile app.',
  MoodleErrorCode.network =>
    'No connection. Check your internet and try again.',
  MoodleErrorCode.accountTaken =>
    'This Moodle account is already linked to another Sparq account.',
  MoodleErrorCode.unknown => 'Could not sign in. Try again.',
};
