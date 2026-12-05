import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/config.dart';

void main() {
  AppConfig config({String url = '', String key = ''}) =>
      AppConfig(supabaseUrl: url, supabaseAnonKey: key, workerUrl: 'w');

  test('defaults from environment have no Supabase and a local worker', () {
    final c = AppConfig.fromEnvironment();
    expect(c.hasSupabase, isFalse);
    expect(c.workerUrl, 'http://localhost:8000');
    expect(c.demoData, isFalse);
  });

  test('hasSupabase needs both URL and key', () {
    expect(config(url: 'https://x.supabase.co').hasSupabase, isFalse);
    expect(config(key: 'k').hasSupabase, isFalse);
    expect(config(url: '  ', key: ' ').hasSupabase, isFalse);
    expect(config(url: 'https://x.supabase.co', key: 'k').hasSupabase, isTrue);
  });
}
