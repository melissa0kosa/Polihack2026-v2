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

  factory AppConfig.fromEnvironment() => const AppConfig(
    supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
    supabaseAnonKey: String.fromEnvironment('SUPABASE_ANON_KEY'),
    workerUrl: String.fromEnvironment(
      'WORKER_URL',
      defaultValue: 'http://localhost:8000',
    ),
    demoData: bool.fromEnvironment('DEMO_DATA'),
  );

  final String supabaseUrl;
  final String supabaseAnonKey;
  final String workerUrl;

  /// Show demo content (in memory) instead of the user's local database.
  final bool demoData;

  /// True when both Supabase values are set; the app runs offline otherwise.
  bool get hasSupabase =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;
}
