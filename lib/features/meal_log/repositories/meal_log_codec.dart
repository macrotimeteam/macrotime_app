import 'dart:convert';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';
import 'package:macro_time/features/meal_log/services/nutrition_calculator.dart';
import 'package:macro_time/features/meal_log/models/serving_unit.dart';

/// Used to restore serving units when loading saved meals.

/// Versioned persistence format kept separate from the Step 1 domain contracts.
class MealLogCodec {
  const MealLogCodec();

  /// Stores calendar dates as strings and nutrition at full numeric precision.
  String encode(Iterable<MealEntry> entries) => jsonEncode({
        'version': 1,
        'entries': entries
            .map((entry) => {
                  'id': entry.id,
                  'date': _dateKey(entry.date),
                  'category': entry.category.name,
                  if (entry.hour != null) 'hour': entry.hour,
                  if (entry.minute != null) 'minute': entry.minute,
                  'foodName': entry.foodName,
                  'servingLabel': entry.servingLabel,

                  /// Save the selected unit by name.
                  /// Null keeps older meals compatible with the same format.
                  'servingUnit': entry.servingUnit?.name,
                  if (entry.referenceFoodId != null)
                    'referenceFoodId': entry.referenceFoodId,
                  if (entry.servingGrams != null)
                    'servingGrams': entry.servingGrams,
                  if (entry.planned) 'planned': true,
                  if (entry.details case final details?)
                    'details': details.toJson(),
                  'servings': entry.servings,
                  'nutritionPerServing': {
                    'calories': entry.nutritionPerServing.calories,
                    'protein': entry.nutritionPerServing.protein,
                    'carbs': entry.nutritionPerServing.carbs,
                    'fat': entry.nutritionPerServing.fat,
                  },
                })
            .toList(),
      });

  /// Validates the whole snapshot; a bad record fails the load rather than
  /// silently losing meals when the next save replaces the file.
  List<MealEntry> decode(String snapshot) {
    try {
      final root = _object(jsonDecode(snapshot));
      if (root['version'] is! int ||
          root['version'] != 1 ||
          root['entries'] is! List) {
        throw const FormatException();
      }
      final entries = <MealEntry>[];
      final ids = <String>{};
      for (final value in root['entries'] as List) {
        final data = _object(value);
        final nutrition = _object(data['nutritionPerServing']);
        final hour = data['hour'];
        final minute = data['minute'];
        if (data['planned'] != null && data['planned'] is! bool)
          throw const FormatException();
        if (minute != null && minute is! int) throw const FormatException();
        if (hour != null && hour is! int) throw const FormatException();
        final entry = MealEntry(
          id: _string(data, 'id'),
          date: _parseDate(_string(data, 'date')),
          category: MealCategory.values.byName(_string(data, 'category')),
          hour: hour as int?,
          minute: minute as int?,
          foodName: _string(data, 'foodName'),
          servingLabel: _string(data, 'servingLabel'),

          /// Load the saved serving unit.
          /// Older meals without this field will continue to work.
          /// An unknown unit is rejected to avoid silently changing saved data.
          servingUnit: data['servingUnit'] == null
              ? null
              : ServingUnit.values.byName(
                  _string(data, 'servingUnit'),
                ),
          referenceFoodId: data['referenceFoodId'] == null
              ? null
              : _string(data, 'referenceFoodId'),
          servingGrams: data['servingGrams'] == null
              ? null
              : _number(data, 'servingGrams'),
          planned: (data['planned'] as bool?) ?? false,
          details: data['details'] == null
              ? null
              : MealPreview.fromJson(data['details'], id: _string(data, 'id')),
          servings: _number(data, 'servings'),
          nutritionPerServing: NutritionValues(
            calories: _number(nutrition, 'calories'),
            protein: _number(nutrition, 'protein'),
            carbs: _number(nutrition, 'carbs'),
            fat: _number(nutrition, 'fat'),
          ),
        );
        if (!ids.add(entry.id)) throw const FormatException();
        const NutritionCalculator().forEntry(entry);
        entries.add(entry);
      }
      return entries;
    } on FormatException {
      throw _invalidSnapshot;
    } on ArgumentError {
      throw _invalidSnapshot;
    }
  }

  static const _invalidSnapshot = MealLogStorageException(
      'Saved meals are invalid or use an unsupported format. Data was preserved.');

  Map<String, dynamic> _object(Object? value) {
    if (value is! Map<String, dynamic>) throw const FormatException();
    return value;
  }

  String _string(Map<String, dynamic> data, String key) {
    final value = data[key];
    if (value is! String) throw const FormatException();
    return value;
  }

  double _number(Map<String, dynamic> data, String key) {
    final value = data[key];
    if (value is! num) throw const FormatException();
    return value.toDouble();
  }

  String _dateKey(DateTime date) => '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  DateTime _parseDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw const FormatException();
    }
    final parts = value.split('-').map(int.parse).toList();
    // Dart normalizes dates such as February 30; reject that instead of moving
    // a saved meal to a different day.
    final date = DateTime(parts[0], parts[1], parts[2]);
    if (_dateKey(date) != value) throw const FormatException();
    return date;
  }
}
