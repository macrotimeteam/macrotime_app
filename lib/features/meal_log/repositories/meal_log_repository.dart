import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_codec.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';
import 'package:macro_time/features/meal_log/services/nutrition_calculator.dart';
import 'package:macro_time/features/meal_log/models/weekly_nutrition_summary.dart';

/// Local CRUD by globally unique, caller-supplied entry IDs.
///
/// Every operation reads the current snapshot. There is no stale in-memory cache
/// to publish after a failed save. Operations sharing a storage key are queued
/// within this isolate, even across repository instances. Use one isolate and
/// one canonical path; other processes/isolates are not coordinated.
class MealLogRepository {
  MealLogRepository(this._storage);

  final MealLogStorage _storage;
  static const _codec = MealLogCodec();
  static final _revisions = <String, int>{};
  int get revision => _revisions[_storage.key] ?? 0;
  static final _pending = <String, Future<void>>{};

  /// Returns an immutable list for the selected calendar day, ignoring its time.
  Future<List<MealEntry>> loadForDate(DateTime date) => _serialize(() async {
        final entries = await _load();
        return List<MealEntry>.unmodifiable(entries.where((entry) =>
            entry.date.year == date.year &&
            entry.date.month == date.month &&
            entry.date.day == date.day));
      });

  Future<List<MealEntry>> loadForDates(Iterable<DateTime> dates) =>
      _serialize(() async {
        return List.unmodifiable(
            (await _load()).where((entry) => dates.contains(entry.date)));
      });

  Future<List<MealEntry>> loadUpcomingPlannedMeals(DateTime from) =>
      _serialize(() async {
        final day = DateTime(from.year, from.month, from.day);
        return (await _load())
            .where((entry) =>
                entry.planned &&
                entry.details != null &&
                !entry.date.isBefore(day))
            .toList()
          ..sort((a, b) {
            final date = a.date.compareTo(b.date);
            return date == 0 ? a.id.compareTo(b.id) : date;
          });
      });

  Future<Map<String, MealEntry>> loadByIds(Set<String> ids) =>
      _serialize(() async => {
            for (final entry in await _load())
              if (ids.contains(entry.id)) entry.id: entry
          });

  static String entryVersion(MealEntry entry) =>
      sha256.convert(utf8.encode(_codec.encode([entry]))).toString();

  /// Commits a Coach turn as one write. Concurrent edits to affected entries
  /// invalidate the turn, while retrying an already applied turn is harmless.
  Future<void> applyCoachChanges({
    required Map<String, MealEntry> expected,
    required List<MealEntry> upserts,
    required List<String> deletes,
    bool avoidConsumedSlots = false,
    Map<String, String?>? expectedVersions,
  }) =>
      _serialize(() async {
        final entries = {for (final entry in await _load()) entry.id: entry};
        bool same(MealEntry? a, MealEntry? b) => a == null || b == null
            ? a == b
            : _codec.encode([a]) == _codec.encode([b]);
        final updates = {for (final entry in upserts) entry.id: entry};
        final ids = {...updates.keys, ...deletes};
        if (ids.length != upserts.length + deletes.length) {
          throw ArgumentError('Duplicate meal change');
        }
        for (final entry in upserts) {
          _validate(entry);
          if (avoidConsumedSlots &&
              entries.values.any((row) =>
                  !row.planned &&
                  row.date == entry.date &&
                  row.category == entry.category)) {
            throw StateError('This meal slot already has food logged');
          }
        }
        for (final id in ids) {
          final current = entries[id];
          final baselineMatches = expectedVersions == null
              ? same(current, expected[id])
              : expectedVersions.containsKey(id) &&
                  (current == null ? null : entryVersion(current)) ==
                      expectedVersions[id];
          if (!baselineMatches && !same(entries[id], updates[id])) {
            throw StateError('Meal Log changed while Coach was working');
          }
        }
        if (ids.every((id) => same(entries[id], updates[id]))) return;
        for (final id in deletes) {
          entries.remove(id);
        }
        entries.addAll(updates);
        await _save(entries.values.toList());
      });

  /// Loads saved meals and calculates nutrition for seven consecutive days.
  Future<WeeklyNutritionSummary> loadWeeklySummary(
    DateTime startDate,
  ) =>
      _serialize(() async {
        // Read saved meals without modifying them.
        final entries = await _load();

        // Calculate nutrition totals for the selected week.
        return const NutritionCalculator().forWeek(startDate, entries);
      });

  /// Adds a validated entry; its ID must be unique across every saved date.
  Future<void> add(MealEntry entry) => _serialize(() async {
        _validate(entry);
        final entries = await _load();
        if (entries.any((existing) => existing.id == entry.id)) {
          throw ArgumentError('A meal with this ID already exists.');
        }
        await _save([...entries, entry]);
      });

  /// Saves multiple meals together after validating all entries.
  Future<void> addBatch(List<MealEntry> newEntries) => _serialize(() async {
        if (newEntries.isEmpty) return;

        final entries = await _load();
        final ids = entries.map((entry) => entry.id).toSet();

        for (final entry in newEntries) {
          _validate(entry);
          if (!ids.add(entry.id)) {
            throw ArgumentError('A meal with this ID already exists.');
          }
        }

        await _save([...entries, ...newEntries]);
      });

  /// Replaces only the matching ID; an unknown ID never becomes an insertion.
  Future<void> update(MealEntry entry) => _serialize(() async {
        _validate(entry);
        final entries = await _load();
        final index = entries.indexWhere((existing) => existing.id == entry.id);
        if (index == -1) throw StateError('The meal to edit was not found.');
        entries[index] = entry;
        await _save(entries);
      });

  /// Moves a planned meal into consumed totals without adding a second entry.
  Future<void> markEaten(String id) => _serialize(() async {
        final entries = await _load();
        final index = entries.indexWhere((entry) => entry.id == id);
        if (index == -1) throw StateError('The planned meal was not found.');
        final entry = entries[index];
        if (!entry.planned) return;
        entries[index] = entry.copyWith(planned: false);
        await _save(entries);
      });

  /// Returns false without writing if the ID is absent. Repeating a deletion
  /// cannot remove the next entry, even when names, dates, and categories match.
  Future<bool> delete(String id) => _serialize(() async {
        if (id.trim().isEmpty) {
          throw ArgumentError('Meal ID must not be blank.');
        }
        final entries = await _load();
        final index = entries.indexWhere((entry) => entry.id == id);
        if (index == -1) return false;
        entries.removeAt(index);
        await _save(entries);
        return true;
      });

  void _validate(MealEntry entry) {
    // Round-trip validation checks the persistence date range and model fields.
    // It also rejects nutrition overflow before any store mutation.
    try {
      _codec.decode(_codec.encode([entry]));
    } on MealLogStorageException {
      throw ArgumentError('Meal entry cannot be stored. Check its fields.');
    }
    const NutritionCalculator().forEntry(entry);
  }

  Future<List<MealEntry>> _load() async {
    try {
      final snapshot = await _storage.read();
      return snapshot == null ? <MealEntry>[] : _codec.decode(snapshot);
    } on MealLogStorageException {
      rethrow;
    } on Exception {
      throw const MealLogStorageException('Could not load saved meals.');
    }
  }

  Future<void> _save(List<MealEntry> entries) async {
    try {
      await _storage.write(_codec.encode(entries));
      _revisions[_storage.key] = revision + 1;
    } on MealLogStorageException {
      rethrow;
    } on Exception {
      throw const MealLogStorageException(
          'Could not save meals. Please retry.');
    }
  }

  // Queue the entire read-change-write operation so concurrent edits in this
  // isolate cannot read the same old snapshot and overwrite each other's work.
  Future<T> _serialize<T>(Future<T> Function() operation) {
    final key = _storage.key;
    final previous = _pending[key] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    // Keep the queue usable after failures without swallowing the caller error.
    final tail =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _pending[key] = tail;
    tail.then((_) {
      if (identical(_pending[key], tail)) _pending.remove(key);
    });
    return result;
  }
}
