import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../db/database.dart';
import 'remote_store.dart';
import 'sync_tables.dart';

/// What one sync round did.
class SyncResult {
  const SyncResult({this.pulled = 0, this.pushed = 0, this.failed = 0});

  /// Rows received from the server.
  final int pulled;

  /// Local rows the server accepted.
  final int pushed;

  /// Local rows the server rejected. They stay dirty and are retried next round.
  final int failed;

  @override
  String toString() =>
      'SyncResult(pulled: $pulled, pushed: $pushed, failed: $failed)';
}

/// Two-way sync between the local database and Supabase (contracts §1).
///
/// * **Pull** per table: rows with `server_updated_at` newer than the newest one stored locally.
///   A local row with an unpushed edit and a newer `updated_at` is kept (last write wins), but
///   server-owned columns are still taken from the server.
/// * **Push** per table, parents first: rows marked `dirty`, with only the columns the app owns.
///   A row is marked clean only if it was not edited again while the push was in flight.
///
/// Pull runs before push, so an older offline edit does not overwrite a newer one on the server.
/// The pull cursor is the newest `server_updated_at` received; pushes do not move it, so rows
/// other devices wrote in the meantime are not skipped.
class SyncService {
  SyncService(
    this._db,
    this._remote, {
    List<SyncTable>? tables,
    this.pageSize = 500,
  }) : _tables = tables ?? syncTables;

  final AppDatabase _db;
  final RemoteStore _remote;
  final List<SyncTable> _tables;
  final int pageSize;

  Future<SyncResult>? _running;

  /// Runs one sync round. Calls made while a round is running wait for that round.
  Future<SyncResult> syncOnce() => _running ??= _run().whenComplete(() {
    _running = null;
  });

  Future<SyncResult> _run() async {
    var pulled = 0;
    var pushed = 0;
    var failed = 0;
    for (final spec in _tables) {
      try {
        pulled += await _pull(spec);
      } catch (e) {
        if (!spec.optional) rethrow;
        // E.g. the server's migration for this table is not applied yet.
        debugPrint('Sync pull of ${spec.name} skipped: $e');
      }
    }
    for (final spec in _tables.where((t) => t.pushable)) {
      final (ok, bad) = await _push(spec);
      pushed += ok;
      failed += bad;
    }
    return SyncResult(pulled: pulled, pushed: pushed, failed: failed);
  }

  // ---------------------------------------------------------------------------
  // Pull
  // ---------------------------------------------------------------------------

  Future<int> _pull(SyncTable spec) async {
    final table = spec.table(_db);
    var since = await _cursor(table);
    var total = 0;
    while (true) {
      final page = await _remote.fetchChanged(
        spec.name,
        since: since,
        limit: pageSize,
      );
      if (page.isEmpty) break;
      await _db.transaction(() => _merge(spec, table, page));
      total += page.length;
      final last = page.last['server_updated_at'];
      if (last == null || page.length < pageSize) break;
      since = DateTime.parse(last as String);
    }
    return total;
  }

  /// Newest `server_updated_at` stored locally, or null when nothing was pulled yet.
  Future<DateTime?> _cursor(TableInfo<Table, DataClass> table) async {
    final column =
        table.columnsByName['server_updated_at']! as GeneratedColumn<DateTime>;
    final max = column.max();
    final query = _db.selectOnly(table)..addColumns([max]);
    return (await query.getSingle()).read(max);
  }

  Future<void> _merge(
    SyncTable spec,
    TableInfo<Table, DataClass> table,
    List<Map<String, Object?>> page,
  ) async {
    final keyColumn = table.columnsByName[spec.key]! as GeneratedColumn<String>;
    final localColumns = table.columnsByName.keys.toSet();
    final ids = [for (final row in page) row[spec.key]! as String];
    final existing = {
      for (final row in await (_db.select(
        table,
      )..where((_) => keyColumn.isIn(ids))).get())
        row.toJson(serializer: const SyncSerializer())[spec.key] as String: row
            .toJson(serializer: const SyncSerializer()),
    };

    for (final remoteRow in page) {
      final remote = {
        for (final entry in remoteRow.entries)
          if (localColumns.contains(entry.key) && entry.key != 'dirty')
            entry.key: entry.value,
      };
      final local = existing[remote[spec.key]];
      final Map<String, Object?> merged;
      if (local != null &&
          local['dirty'] == true &&
          _isAfter(local['updated_at'], remote['updated_at'])) {
        // Unpushed local edit is newer: keep it, but take the server-owned columns.
        merged = {
          ...local,
          for (final column in spec.remoteOwned) column: remote[column],
          for (final MapEntry(key: column, value: values)
              in spec.remoteOwnedValues.entries)
            if (values.contains(remote[column]) &&
                !(spec.localRequestValues[column]?.contains(local[column]) ??
                    false))
              column: remote[column],
          'server_updated_at': remote['server_updated_at'],
        };
      } else {
        merged = {
          ...remote,
          for (final column in spec.localOnly) column: local?[column],
          'dirty': false,
        };
      }
      await _db
          .into(table)
          .insertOnConflictUpdate(
            spec.fromJson(merged, serializer: const SyncSerializer()),
          );
    }
  }

  static bool _isAfter(Object? a, Object? b) {
    if (a == null) return false;
    if (b == null) return true;
    return DateTime.parse(a as String).isAfter(DateTime.parse(b as String));
  }

  // ---------------------------------------------------------------------------
  // Push
  // ---------------------------------------------------------------------------

  Future<(int, int)> _push(SyncTable spec) async {
    final table = spec.table(_db);
    await spec.beforePush?.call(_db);
    final dirty = table.columnsByName['dirty']! as GeneratedColumn<bool>;
    final rows = await (_db.select(
      table,
    )..where((_) => dirty.equals(true))).get();
    if (rows.isEmpty) return (0, 0);

    var ok = 0;
    var bad = 0;
    for (var i = 0; i < rows.length; i += pageSize) {
      for (final batch in _byKeySet(spec, rows.skip(i).take(pageSize))) {
        try {
          await _remote.upsert(spec.name, [
            for (final (_, json) in batch) json,
          ], onConflict: spec.onConflict);
          for (final (row, _) in batch) {
            await _markClean(spec, table, row);
          }
          ok += batch.length;
        } catch (e) {
          // One bad row fails the whole batch: retry row by row so the others still go through.
          debugPrint(
            'Sync push of ${spec.name} failed, retrying row by row: $e',
          );
          for (final (row, json) in batch) {
            try {
              await _remote.upsert(spec.name, [
                json,
              ], onConflict: spec.onConflict);
              await _markClean(spec, table, row);
              ok++;
            } catch (e) {
              debugPrint('Sync push of ${spec.name} row rejected: $e');
              bad++;
            }
          }
        }
      }
    }
    return (ok, bad);
  }

  /// Splits [rows] into batches whose pushed JSON has the same keys, in first-seen order (#293).
  ///
  /// [SyncTable.toRemote] leaves some keys out per row (a lecture's worker-owned `status`,
  /// `omitWhenNull` columns). A bulk upsert sends the union of the keys and PostgREST fills a
  /// missing one with NULL, which breaks a `not null` column or would overwrite the server's
  /// value. Each key set is therefore upserted on its own.
  static List<List<(DataClass, Map<String, Object?>)>> _byKeySet(
    SyncTable spec,
    Iterable<DataClass> rows,
  ) {
    final groups = <String, List<(DataClass, Map<String, Object?>)>>{};
    for (final row in rows) {
      final json = spec.toRemote(row);
      final keys = (json.keys.toList()..sort()).join(',');
      groups.putIfAbsent(keys, () => []).add((row, json));
    }
    return groups.values.toList();
  }

  /// Clears `dirty` unless the row was edited again after it was read for the push.
  Future<void> _markClean(
    SyncTable spec,
    TableInfo<Table, DataClass> table,
    DataClass row,
  ) async {
    final json = row.toJson(serializer: const SyncSerializer());
    await _db.customUpdate(
      'UPDATE ${table.actualTableName} SET dirty = 0 '
      // Compared as instants, not text: a default value is stored in SQLite's own format.
      'WHERE ${spec.key} = ? AND julianday(updated_at) = julianday(?)',
      variables: [
        Variable<String>(json[spec.key]! as String),
        Variable<DateTime>(DateTime.parse(json['updated_at']! as String)),
      ],
      updates: {table},
    );
  }
}
