import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

typedef FoodServingMeasure = ({double grams, String description});

/// An offline catalog extracted from USDA FoodData Central SR Legacy.
class FoodDataCentral {
  FoodDataCentral._(
      this.foods, this.recommended, this.wholeFruitGrams, this.servingMeasures);

  static FoodDataCentral? _loaded;
  static FoodDataCentral? get loaded => _loaded;

  static Future<FoodDataCentral> load() async => _loaded ??= await _read();

  final List<FoodRecord> foods;
  final List<FoodRecord> recommended;
  final Map<String, double> wholeFruitGrams;
  final Map<String, Map<String, FoodServingMeasure>> servingMeasures;

  static Future<FoodDataCentral> _read() async {
    final data =
        jsonDecode(await rootBundle.loadString('assets/food_data_central.json'))
            as Map;
    final foods = <FoodRecord>[];
    final recommended = <FoodRecord>[];
    final wholeFruitGrams = <String, double>{};
    final servingMeasures = <String, Map<String, FoodServingMeasure>>{};
    for (final row in data['foods'] as List) {
      final food = FoodRecord(
        id: 'fdc_${row['fdcId']}',
        name: row['name'] as String,
        type: 'generic',
        source: 'usda_food_data_central',
        servingSize: 100,
        servingUnit: 'g',
        preparationState: row['preparationState'] as String?,
        calories: (row['calories'] as num).toDouble(),
        protein: (row['protein'] as num).toDouble(),
        carbs: (row['carbs'] as num).toDouble(),
        fat: (row['fat'] as num).toDouble(),
      );
      foods.add(food);
      if (row['recommended'] == true) recommended.add(food);
      if (row['photoPortionGrams'] case final num grams) {
        wholeFruitGrams[food.name.toLowerCase()] = grams.toDouble();
      }
      if (row['servingMeasures'] case final Map measures) {
        servingMeasures[food.id] = Map.unmodifiable({
          for (final entry in measures.entries)
            entry.key as String: (
              grams: (entry.value['grams'] as num).toDouble(),
              description: entry.value['description'] as String,
            ),
        });
      }
    }
    return FoodDataCentral._(
        List.unmodifiable(foods),
        List.unmodifiable(recommended),
        Map.unmodifiable(wholeFruitGrams),
        Map.unmodifiable(servingMeasures));
  }
}
