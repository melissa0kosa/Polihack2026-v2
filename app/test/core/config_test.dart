import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/config.dart';

/// Build-time values pasted with stray spaces must not break the app (#252).
void main() {
  test('addresses and key are trimmed, trailing slashes dropped', () {
    final config = AppConfig.clean(
      supabaseUrl: ' https://abc.supabase.co/ \n',
      supabaseAnonKey: '  key \n',
      workerUrl: '\thttps://worker.example.com//  ',
    );
    expect(config.supabaseUrl, 'https://abc.supabase.co');
    expect(config.supabaseAnonKey, 'key');
    expect(config.workerUrl, 'https://worker.example.com');
    expect(config.hasSupabase, isTrue);
  });

  test('empty values stay empty: the app runs local only', () {
    final config = AppConfig.clean(
      supabaseUrl: '   ',
      supabaseAnonKey: '',
      workerUrl: ' ',
    );
    expect(config.supabaseUrl, isEmpty);
    expect(config.hasSupabase, isFalse);
  });

  test('the build without values uses the local worker', () {
    expect(AppConfig.fromEnvironment().workerUrl, 'http://localhost:8000');
  });
}
