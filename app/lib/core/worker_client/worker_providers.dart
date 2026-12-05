import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import 'worker_client.dart';

/// Current Supabase access token, or null when signed out or when Supabase is
/// not initialized (offline / demo mode). Overridable in tests.
final accessTokenProvider = Provider<AccessTokenProvider>((ref) {
  return () {
    try {
      return Supabase.instance.client.auth.currentSession?.accessToken;
    } on Object {
      return null; // Supabase.initialize() was not called
    }
  };
});

/// The worker client, pointed at `WORKER_URL` (see [AppConfig]).
final workerClientProvider = Provider<WorkerClient>((ref) {
  return WorkerClient(
    baseUrl: AppConfig.fromEnvironment().workerUrl,
    accessToken: ref.watch(accessTokenProvider),
  );
});
