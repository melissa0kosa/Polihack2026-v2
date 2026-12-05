/// Build-time configuration, passed with `--dart-define`.
///
/// ```
/// flutter run -d windows \
///   --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
///   --dart-define=SUPABASE_ANON_KEY=<anon key> \
///   --dart-define=WORKER_URL=http://localhost:8000
/// ```
class AppConfig {
  const AppConfig({
    required this.supabaseUrl,
    required this.supabaseAnonKey,
    required this.workerUrl,
  });

  factory AppConfig.fromEnvironment() => const AppConfig(
    supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
    supabaseAnonKey: String.fromEnvironment('SUPABASE_ANON_KEY'),
    workerUrl: String.fromEnvironment(
      'WORKER_URL',
      defaultValue: 'http://localhost:8000',
    ),
  );

  final String supabaseUrl;
  final String supabaseAnonKey;
  final String workerUrl;

  /// True when both Supabase values are set; the app runs offline otherwise.
  bool get hasSupabase =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;
}
