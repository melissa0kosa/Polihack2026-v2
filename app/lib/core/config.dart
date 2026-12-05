/// Build-time configuration, passed with `--dart-define`.
///
/// ```
/// flutter run -d windows \
///   --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
///   --dart-define=SUPABASE_ANON_KEY=<anon key> \
///   --dart-define=WORKER_URL=http://localhost:8000
/// ```
///
/// `--dart-define=DEMO_DATA=true` shows built-in demo content instead of the local database.
/// `--dart-define-from-file=.env` reads the values from `app/.env` (git-ignored).
class AppConfig {
  const AppConfig({
    required this.supabaseUrl,
    required this.supabaseAnonKey,
    required this.workerUrl,
    this.demoData = false,
  });

  /// The values given at build time, cleaned with [AppConfig.clean] (#252).
  factory AppConfig.fromEnvironment() => AppConfig.clean(
    supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
    supabaseAnonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
    workerUrl: const String.fromEnvironment(
      'WORKER_URL',
      defaultValue: 'http://localhost:8000',
    ),
    demoData: const bool.fromEnvironment('DEMO_DATA'),
  );

  /// Trims spaces and line breaks around every value (e.g. pasted into a GitHub variable
  /// as ` https://…`) and drops trailing `/` from the two addresses (#252).
  factory AppConfig.clean({
    required String supabaseUrl,
    required String supabaseAnonKey,
    required String workerUrl,
    bool demoData = false,
  }) => AppConfig(
    supabaseUrl: _address(supabaseUrl),
    supabaseAnonKey: supabaseAnonKey.trim(),
    workerUrl: _address(workerUrl),
    demoData: demoData,
  );

  static String _address(String value) {
    var url = value.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  final String supabaseUrl;
  final String supabaseAnonKey;
  final String workerUrl;

  /// Show demo content (in memory) instead of the user's local database.
  final bool demoData;

  /// True when both Supabase values are set; the app runs offline otherwise.
  bool get hasSupabase =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;
}
