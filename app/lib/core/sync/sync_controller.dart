import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'sync_service.dart';

/// Runs [SyncService] in the background:
///
/// * once at [start],
/// * shortly after local changes ([notifyLocalChange], debounced),
/// * every [interval] otherwise, to pick up changes from other devices and the worker,
/// * and, after a failure (e.g. offline), again with exponential backoff up to [maxBackoff],
///   so changes made offline go out as soon as the network is back.
///
/// Sync only runs while [canSync] returns true (a user is signed in).
class SyncController {
  SyncController(
    this._service, {
    required this.canSync,
    this.interval = const Duration(minutes: 1),
    this.debounce = const Duration(seconds: 2),
    this.minBackoff = const Duration(seconds: 5),
    this.maxBackoff = const Duration(minutes: 5),
  });

  final SyncService _service;
  final bool Function() canSync;
  final Duration interval;
  final Duration debounce;
  final Duration minBackoff;
  final Duration maxBackoff;

  Timer? _timer;
  int _failures = 0;
  bool _started = false;
  bool _busy = false;
  final _rounds = <Future<SyncResult?>>{};

  final _results = StreamController<SyncResult>.broadcast();

  /// Result of each finished round.
  Stream<SyncResult> get results => _results.stream;

  /// Consecutive failed rounds (0 when the last round succeeded).
  int get failures => _failures;

  void start() {
    if (_started) return;
    _started = true;
    _schedule(Duration.zero);
  }

  /// Call after the app writes to the local database. Ignored while a round is running, since
  /// the round's own writes would otherwise schedule another one.
  void notifyLocalChange() {
    if (_started && !_busy && _failures == 0) _schedule(debounce);
  }

  /// Runs a round now (e.g. after sign-in or a "sync now" button).
  Future<SyncResult?> syncNow() => _tick();

  /// Completes when no round is running, e.g. before wiping the database on sign-out, so a
  /// round in progress cannot write the previous user's rows back.
  Future<void> idle() async {
    while (_rounds.isNotEmpty) {
      await Future.wait(_rounds.toList());
    }
  }

  void dispose() {
    _started = false;
    _timer?.cancel();
    _results.close();
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, _tick);
  }

  Future<SyncResult?> _tick() {
    final round = _runRound(); // never throws
    _rounds.add(round);
    return round.whenComplete(() => _rounds.remove(round));
  }

  Future<SyncResult?> _runRound() async {
    _timer?.cancel();
    if (!canSync()) {
      if (_started) _schedule(interval);
      return null;
    }
    _busy = true;
    try {
      final result = await _service.syncOnce();
      _failures = 0;
      if (!_results.isClosed) _results.add(result);
      if (_started) _schedule(interval);
      return result;
    } catch (e) {
      _failures++;
      final backoff = Duration(
        milliseconds: min(
          maxBackoff.inMilliseconds,
          minBackoff.inMilliseconds * pow(2, _failures - 1).toInt(),
        ),
      );
      debugPrint('Sync failed ($_failures in a row), retrying in $backoff: $e');
      if (_started) _schedule(backoff);
      return null;
    } finally {
      _busy = false;
    }
  }
}
