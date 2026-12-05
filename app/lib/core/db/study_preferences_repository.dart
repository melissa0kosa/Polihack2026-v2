import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../planner/activity.dart' show StudyMix, TaskOrder;
import '../planner/planner.dart' show CalendarDate;
import 'database.dart';

export '../planner/activity.dart' show StudyMix, TaskOrder;

/// A time of day, `"HH:MM"` in the user's local time.
class TimeOfDayValue {
  const TimeOfDayValue(this.hour, this.minute)
    : assert(hour >= 0 && hour < 24),
      assert(minute >= 0 && minute < 60);

  /// Parses `"HH:MM"` (24-hour); null when it isn't one.
  static TimeOfDayValue? tryParse(String? value) {
    final m = RegExp(r'^([01][0-9]|2[0-3]):([0-5][0-9])$')
        .firstMatch(value ?? '');
    if (m == null) return null;
    return TimeOfDayValue(int.parse(m[1]!), int.parse(m[2]!));
  }

  final int hour;
  final int minute;

  String get value =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      other is TimeOfDayValue && other.hour == hour && other.minute == minute;

  @override
  int get hashCode => Object.hash(hour, minute);

  @override
  String toString() => value;
}

/// How the student likes to study (contracts §2.15, v7). One per user; when nothing is stored
/// yet every field has its default, so the planner and screens can always read one.
class StudyPreferences {
  const StudyPreferences({
    this.sessionMinutes = defaultSessionMinutes,
    this.breakMinutes = defaultBreakMinutes,
    this.restDays = const {},
    this.preferredTime,
    this.taskOrder = TaskOrder.courseOrder,
    this.mix = StudyMix.balanced,
    this.adaptToActivity = true,
    this.aiAdvice = false,
    this.breakDates = const {},
  });

  static const defaultSessionMinutes = 45;
  static const defaultBreakMinutes = 10;
  static const minSessionMinutes = 15;
  static const maxSessionMinutes = 120;
  static const maxBreakMinutes = 30;

  /// At most this many [breakDates] (§2.15).
  static const maxBreakDates = 120;

  /// Break dates further back than this are removed when saving (§2.15).
  static const keepPastBreakDays = 30;

  /// When [preferredTime] is null (§2.15).
  static const defaultTime = TimeOfDayValue(18, 0);

  /// Length of one study block, 15–120 in steps of 5.
  final int sessionMinutes;

  /// Break between blocks, 0–30.
  final int breakMinutes;

  /// Weekdays with nothing planned, as [DateTime.monday] … [DateTime.sunday].
  final Set<int> restDays;

  /// When the daily reminder fires; null means [defaultTime]. Use [reminderTime].
  final TimeOfDayValue? preferredTime;
  final TaskOrder taskOrder;
  final StudyMix mix;

  /// Use pace, skipped weekdays and weak lectures when planning.
  final bool adaptToActivity;

  /// Ask the worker for advice (opt-in: it sends a study summary to the AI provider).
  final bool aiAdvice;

  /// Specific days off (holidays, a trip): nothing is planned on them for any course (§2.15,
  /// v10).
  final Set<CalendarDate> breakDates;

  TimeOfDayValue get reminderTime => preferredTime ?? defaultTime;

  bool isRestDay(int weekday) => restDays.contains(weekday);

  bool isBreakDate(CalendarDate date) => breakDates.contains(date);

  StudyPreferences copyWith({
    int? sessionMinutes,
    int? breakMinutes,
    Set<int>? restDays,
    TimeOfDayValue? preferredTime,
    bool clearPreferredTime = false,
    TaskOrder? taskOrder,
    StudyMix? mix,
    bool? adaptToActivity,
    bool? aiAdvice,
    Set<CalendarDate>? breakDates,
  }) => StudyPreferences(
    sessionMinutes: sessionMinutes ?? this.sessionMinutes,
    breakMinutes: breakMinutes ?? this.breakMinutes,
    restDays: restDays ?? this.restDays,
    preferredTime: clearPreferredTime
        ? null
        : (preferredTime ?? this.preferredTime),
    taskOrder: taskOrder ?? this.taskOrder,
    mix: mix ?? this.mix,
    adaptToActivity: adaptToActivity ?? this.adaptToActivity,
    aiAdvice: aiAdvice ?? this.aiAdvice,
    breakDates: breakDates ?? this.breakDates,
  );

  /// The same preferences brought within the contract's ranges, so a save never breaks the
  /// database checks: session rounded to steps of 5 and clamped, break clamped, only real
  /// weekdays kept, break dates from [today] minus [keepPastBreakDays] on (when [today] is
  /// given) and at most [maxBreakDates] of them, the latest kept.
  StudyPreferences normalized({CalendarDate? today}) => copyWith(
    sessionMinutes: ((sessionMinutes / 5).round() * 5).clamp(
      minSessionMinutes,
      maxSessionMinutes,
    ),
    breakMinutes: breakMinutes.clamp(0, maxBreakMinutes),
    restDays: restDays
        .where((d) => d >= DateTime.monday && d <= DateTime.sunday)
        .toSet(),
    breakDates: _keptBreakDates(today),
  );

  Set<CalendarDate> _keptBreakDates(CalendarDate? today) {
    final from = today?.addDays(-keepPastBreakDays);
    final kept = [
      for (final d in breakDates)
        if (from == null || d.compareTo(from) >= 0) d,
    ]..sort();
    return kept.length <= maxBreakDates
        ? (kept.length == breakDates.length ? breakDates : kept.toSet())
        : kept.sublist(kept.length - maxBreakDates).toSet();
  }

  @override
  bool operator ==(Object other) =>
      other is StudyPreferences &&
      other.sessionMinutes == sessionMinutes &&
      other.breakMinutes == breakMinutes &&
      other.restDays.length == restDays.length &&
      other.restDays.containsAll(restDays) &&
      other.preferredTime == preferredTime &&
      other.taskOrder == taskOrder &&
      other.mix == mix &&
      other.adaptToActivity == adaptToActivity &&
      other.aiAdvice == aiAdvice &&
      other.breakDates.length == breakDates.length &&
      other.breakDates.containsAll(breakDates);

  @override
  int get hashCode => Object.hash(
    sessionMinutes,
    breakMinutes,
    Object.hashAllUnordered(restDays),
    preferredTime,
    taskOrder,
    mix,
    adaptToActivity,
    aiAdvice,
    Object.hashAllUnordered(breakDates),
  );
}

const _weekdayKeys = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

/// Reads and saves the [StudyPreferences] row (contracts §2.15). The local database holds one
/// user's data at a time (it is wiped on sign-out), so there is at most one live row.
class StudyPreferencesRepository {
  StudyPreferencesRepository(
    this._db, {
    DateTime Function()? clock,
    Random? random,
  }) : _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  final AppDatabase _db;
  final DateTime Function() _clock;
  final Random _random;

  /// The current preferences, defaults while nothing is stored; emits again on every change,
  /// including ones pulled by sync.
  Stream<StudyPreferences> watch() =>
      _liveRow().watchSingleOrNull().map(_fromRow).distinct();

  Future<StudyPreferences> load() async =>
      _fromRow(await _liveRow().getSingleOrNull());

  /// Saves [preferences] (normalized to the contract's ranges) and marks the row for sync.
  /// The row is created the first time something is saved. Saving unchanged preferences
  /// writes nothing.
  Future<void> save(StudyPreferences preferences) async {
    final p = preferences.normalized(today: CalendarDate.of(_clock()));
    await _db.transaction(() async {
      final existing = await _liveRow().getSingleOrNull();
      if (existing != null && _fromRow(existing) == p) return;
      final now = _clock().toUtc();
      final values = StudyPreferencesCompanion(
        sessionMinutes: Value(p.sessionMinutes),
        breakMinutes: Value(p.breakMinutes),
        restDays: Value(
          jsonEncode([
            for (var d = DateTime.monday; d <= DateTime.sunday; d++)
              if (p.restDays.contains(d)) _weekdayKeys[d - 1],
          ]),
        ),
        preferredTime: Value(p.preferredTime?.value),
        taskOrder: Value(p.taskOrder.value),
        mix: Value(p.mix.value),
        adaptToActivity: Value(p.adaptToActivity),
        aiAdvice: Value(p.aiAdvice),
        breakDates: Value(
          jsonEncode([for (final d in p.breakDates.toList()..sort()) '$d']),
        ),
        updatedAt: Value(now),
        dirty: const Value(true),
      );
      if (existing != null) {
        await (_db.update(
          _db.studyPreferences,
        )..where((r) => r.id.equals(existing.id))).write(values);
      } else {
        await _db
            .into(_db.studyPreferences)
            .insert(values.copyWith(id: Value(_uuid()), createdAt: Value(now)));
      }
    });
  }

  /// The live row. If two devices each created one before syncing, the one the server holds
  /// wins (it came back by pull), then the oldest, so every device reads and saves to the same
  /// row. The other is folded into it by [mergeDuplicates] at the next sync.
  Selectable<StudyPreferencesRow> _liveRow() => _liveRows(_db)..limit(1);

  static SimpleSelectStatement<$StudyPreferencesTable, StudyPreferencesRow>
  _liveRows(AppDatabase db) => db.select(db.studyPreferences)
    ..where((r) => r.deletedAt.isNull())
    ..orderBy([
      (r) => OrderingTerm.asc(r.serverUpdatedAt.isNull()),
      (r) => OrderingTerm.asc(r.createdAt),
      (r) => OrderingTerm.asc(r.id),
    ]);

  /// Folds duplicate rows into the server's row before a push (#247).
  ///
  /// The server allows one live row per user. A device that created its row before pulling
  /// another device's row (two devices, or a fresh database after signing in again) would have
  /// its row rejected on every push, so its changes would never reach other devices. Here every
  /// live row the server never accepted (no `server_updated_at`) is merged into the live row
  /// that came from the server: its values win if it was edited later (last write wins,
  /// contracts §1), and it is soft-deleted. The tombstone is pushed too, which the server
  /// accepts because its unique index covers live rows only.
  ///
  /// Without a row from the server nothing changes: a row rejected because another device
  /// pushed between this device's pull and push is resolved after the next pull.
  static Future<void> mergeDuplicates(
    AppDatabase db, {
    DateTime Function()? clock,
  }) => db.transaction(() async {
    final rows = await _liveRows(db).get();
    if (rows.length < 2 || rows.first.serverUpdatedAt == null) return;
    var winner = rows.first;
    final now = (clock ?? DateTime.now)().toUtc();
    for (final duplicate in rows.skip(1)) {
      if (duplicate.serverUpdatedAt != null) continue;
      if (duplicate.updatedAt.isAfter(winner.updatedAt)) {
        // Every preference column, including ones added later: only the identity and sync
        // columns stay the winner's.
        await (db.update(
          db.studyPreferences,
        )..where((r) => r.id.equals(winner.id))).write(
          duplicate
              .toCompanion(false)
              .copyWith(
                id: const Value.absent(),
                createdAt: const Value.absent(),
                deletedAt: const Value.absent(),
                serverUpdatedAt: const Value.absent(),
                dirty: const Value(true),
              ),
        );
        winner = await (db.select(
          db.studyPreferences,
        )..where((r) => r.id.equals(winner.id))).getSingle();
      }
      await (db.update(
        db.studyPreferences,
      )..where((r) => r.id.equals(duplicate.id))).write(
        StudyPreferencesCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          dirty: const Value(true),
        ),
      );
    }
  });

  static StudyPreferences _fromRow(StudyPreferencesRow? row) {
    if (row == null) return const StudyPreferences();
    return StudyPreferences(
      sessionMinutes: row.sessionMinutes,
      breakMinutes: row.breakMinutes,
      restDays: _parseWeekdays(row.restDays),
      preferredTime: TimeOfDayValue.tryParse(row.preferredTime),
      taskOrder: TaskOrder.parse(row.taskOrder),
      mix: StudyMix.parse(row.mix),
      adaptToActivity: row.adaptToActivity,
      aiAdvice: row.aiAdvice,
      breakDates: parseBreakDates(row.breakDates),
    ).normalized();
  }

  static Set<int> _parseWeekdays(String json) {
    try {
      final list = jsonDecode(json);
      if (list is! List) return const {};
      return {
        for (final d in list)
          if (_weekdayKeys.indexOf('$d') case final i when i >= 0) i + 1,
      };
    } on FormatException {
      return const {};
    }
  }

  /// The valid `YYYY-MM-DD` dates of a JSON array; anything else is skipped.
  static Set<CalendarDate> parseBreakDates(String json) {
    try {
      final list = jsonDecode(json);
      if (list is! List) return const {};
      final dates = <CalendarDate>{};
      for (final d in list) {
        if (d is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(d)) {
          continue;
        }
        final date = CalendarDate.parse(d);
        if ('$date' == d) dates.add(date); // not 2026-02-30
      }
      return dates;
    } on FormatException {
      return const {};
    }
  }

  /// Random UUID v4 (contracts §1: whoever creates a row creates its id).
  String _uuid() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}'
        '-${h.substring(16, 20)}-${h.substring(20)}';
  }
}

final studyPreferencesRepositoryProvider = Provider<StudyPreferencesRepository>(
  (ref) => StudyPreferencesRepository(ref.watch(appDatabaseProvider)),
);

/// The current preferences, for screens and the planner.
final studyPreferencesProvider = StreamProvider<StudyPreferences>(
  (ref) => ref.watch(studyPreferencesRepositoryProvider).watch(),
);
