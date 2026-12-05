import 'package:supabase_flutter/supabase_flutter.dart';

/// The server side of sync. [SupabaseRemoteStore] in the app, a fake in tests.
abstract interface class RemoteStore {
  /// Rows of [table] with `server_updated_at > since` (all rows when [since] is null), oldest
  /// first, at most [limit]. Rows include soft-deleted ones.
  Future<List<Map<String, Object?>>> fetchChanged(
    String table, {
    DateTime? since,
    required int limit,
  });

  /// Inserts or updates [rows] in [table]. Throws when the server rejects them.
  Future<void> upsert(
    String table,
    List<Map<String, Object?>> rows, {
    required String onConflict,
  });
}

/// [RemoteStore] on Supabase. Row-level security limits every query to the signed-in user's
/// rows, and `user_id` defaults to that user on insert (supabase/migrations).
class SupabaseRemoteStore implements RemoteStore {
  SupabaseRemoteStore(this._client);

  final SupabaseClient _client;

  @override
  Future<List<Map<String, Object?>>> fetchChanged(
    String table, {
    DateTime? since,
    required int limit,
  }) async {
    var query = _client.from(table).select();
    if (since != null) {
      query = query.gt('server_updated_at', since.toUtc().toIso8601String());
    }
    return query.order('server_updated_at', ascending: true).limit(limit);
  }

  @override
  Future<void> upsert(
    String table,
    List<Map<String, Object?>> rows, {
    required String onConflict,
  }) async {
    if (rows.isEmpty) return;
    await _client.from(table).upsert(rows, onConflict: onConflict);
  }
}
