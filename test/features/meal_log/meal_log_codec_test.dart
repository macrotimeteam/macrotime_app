import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_codec.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';
import 'package:macro_time/features/meal_log/models/serving_unit.dart'; /// Provides the serving units used by Meal Log entries.

void main() {
  const codec = MealLogCodec();
  final entry = MealEntry(
    id: 'id',
    date: DateTime(2026, 10, 11),
    category: MealCategory.snack,
    foodName: 'Fruit',
    servingLabel: '1 piece',
    servings: 1,
    nutritionPerServing:
        NutritionValues(calories: 100, protein: 1, carbs: 20, fat: 0),
  );

  Map<String, dynamic> record() =>
      (jsonDecode(codec.encode([entry])) as Map<String, dynamic>)['entries'][0]
          as Map<String, dynamic>;

  void rejectRecord(Map<String, dynamic> value) {
    expect(
        () => codec.decode(jsonEncode({
              'version': 1,
              'entries': [value]
            })),
        throwsA(isA<MealLogStorageException>()));
  }

  test('all categories and integer nutrition survive serialization', () {
    for (final category in MealCategory.values) {
      final decoded = codec
          .decode(codec.encode([entry.copyWith(category: category)]))
          .single;
      expect(decoded.category, category);
      expect(decoded.id, entry.id);
      expect(decoded.nutritionPerServing.fat, 0);
    }
    expect(codec.decode('{"version":1,"entries":[]}'), isEmpty);
  });

  test('malformed root shapes and schema versions are rejected', () {
    for (final snapshot in [
      '',
      'null',
      '[]',
      '{}',
      '{"version":1,"entries":null}',
      '{"version":1.0,"entries":[]}',
      '{"version":2,"entries":[]}',
      '{"version":1,"entries":[null]}'
    ]) {
      expect(() => codec.decode(snapshot),
          throwsA(isA<MealLogStorageException>()));
    }
  });

  test('missing fields never default to zero or empty strings', () {
  /// Check that all required meal fields are present.
  for (final key in record().keys) {
  /// Serving unit is optional so older saved meals still work.
  if (key == 'servingUnit') continue;

  /// Reject meals that are missing required fields.
  rejectRecord(record()..remove(key));
}
    for (final key in ['calories', 'protein', 'carbs', 'fat']) {
      final value = record();
      (value['nutritionPerServing'] as Map).remove(key);
      rejectRecord(value);
    }
  });

  test('impossible dates and timestamps are rejected without normalization',
      () {
    for (final date in [
      '2026-02-30',
      '2026-13-01',
      '2026-00-01',
      '2026-10-00',
      '2026-1-1',
      '2026-10-11T23:00:00Z'
    ]) {
      rejectRecord({...record(), 'date': date});
    }
  });

  test('invalid enum, strings, portions, and nutrient values are rejected', () {
    for (final update in [
      {'category': 'unknown'},
      {'id': ' '},
      {'foodName': ''},
      {'servingLabel': ' '},
      {'servings': 0},
      {'servings': -1},
      {'servings': '1'},
      {'id': 7},
      {'nutritionPerServing': null},
    ]) {
      rejectRecord({...record(), ...update});
    }
    for (final key in ['calories', 'protein', 'carbs', 'fat']) {
      for (final invalid in [-1, 'unknown', null]) {
        final value = record();
        (value['nutritionPerServing'] as Map)[key] = invalid;
        rejectRecord(value);
      }
    }
  });

  test('duplicate IDs on separate days reject the whole snapshot', () {
    final snapshot =
        codec.encode([entry, entry.copyWith(date: DateTime(2026, 10, 12))]);
    expect(
        () => codec.decode(snapshot), throwsA(isA<MealLogStorageException>()));
  });
  test('serving units save and load correctly', () {
  /// Test every supported serving unit.
  for (final unit in ServingUnit.values) {
    /// Create a meal with the selected unit.
    final meal = entry.copyWith(servingUnit: unit);

    // Save and load the meal.
    final saved = codec.encode([meal]);
    final loaded = codec.decode(saved).single;

    /// Confirm the serving unit was preserved.
    expect(loaded.servingUnit, unit);
  }
  });
  test('older meals without serving units still load', () {
  /// Create a saved meal record.
  final oldRecord = record();

  /// Remove the serving unit to simulate an older saved meal.
  oldRecord.remove('servingUnit');

  /// Load the older meal.
  final saved = jsonEncode({
    'version': 1,
    'entries': [oldRecord],
  });

  final loaded = codec.decode(saved).single;

  /// Older meals should load without a serving unit.
  expect(loaded.servingUnit, isNull);
  expect(loaded.foodName, 'Fruit');
});
}
