import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../db/database.dart';
import 'remote_store.dart';
import 'sync_controller.dart';
import 'sync_service.dart';

/// The Supabase client, or null when `Supabase.initialize()` was not called (no `SUPABASE_URL`
/// / `SUPABASE_ANON_KEY` configured: the app then runs local only).
final supabaseClientProvider = Provider<SupabaseClient?>((ref) {
  try {
    return Supabase.instance.client;
  } on Object {
    return null;
  }
});

/// Background sync, or null when Supabase is not configured.
///
/// Started on first read. Syncs while a user is signed in: at start, right after sign-in,
/// shortly after local changes, every minute, and with backoff while offline.
final syncControllerProvider = Provider<SyncController?>((ref) {
  final client = ref.watch(supabaseClientProvider);
  if (client == null) return null;
  final db = ref.watch(appDatabaseProvider);

  final controller = SyncController(
    SyncService(db, SupabaseRemoteStore(client)),
    canSync: () => client.auth.currentSession != null,
  );
  final subscriptions = <StreamSubscription<Object?>>[
    db.tableUpdates().listen((_) => controller.notifyLocalChange()),
    client.auth.onAuthStateChange.listen((state) {
      if (state.event == AuthChangeEvent.signedIn) controller.syncNow();
    }),
  ];
  ref.onDispose(() {
    for (final s in subscriptions) {
      s.cancel();
    }
    controller.dispose();
  });
  controller.start();
  return controller;
});
