import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/config.dart';
import 'core/sync/sync_providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Supabase is optional: without SUPABASE_URL / SUPABASE_ANON_KEY the app runs local only.
  final config = AppConfig.fromEnvironment();
  if (config.hasSupabase) {
    try {
      await Supabase.initialize(
        url: config.supabaseUrl,
        publishableKey: config.supabaseAnonKey,
      );
    } on Object catch (e) {
      debugPrint('Supabase not available, running local only: $e');
    }
  }

  final container = ProviderContainer();
  // Starts background sync (no-op without Supabase or while signed out).
  container.read(syncControllerProvider);
  runApp(
    UncontrolledProviderScope(container: container, child: const StudyApp()),
  );
}
