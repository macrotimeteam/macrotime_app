import 'package:macro_time/features/ai_coach/models/plan_validation.dart';

/// Amounts per described serving. Unknown optional nutrients stay absent.
class MealNutrition {
  MealNutrition.fromJson(Object? raw) : values = _parse(raw);
  final Map<String, double> values;
  static const macros = ['calories', 'protein', 'carbs', 'fat'];
  static const optional = [
    'saturatedFat',
    'transFat',
    'cholesterol',
    'sodium',
    'fiber',
    'totalSugars',
    'addedSugars',
    'vitaminD',
    'calcium',
    'iron',
    'potassium'
  ];

  static Map<String, double> _parse(Object? raw) {
    final map = planObject(raw);
    if (map.keys.any((key) => ![...macros, ...optional].contains(key))) {
      throw const FormatException('Unknown nutrient');
    }
    return Map.unmodifiable({
      for (final key in macros) key: planNumber(map[key]),
      for (final key in optional)
        if (map[key] != null) key: planNumber(map[key]),
    });
  }

  double? operator [](String key) => values[key];
  String get macroSummary => '${numberLabel(values['calories']!)} cal · '
      '${numberLabel(values['protein']!)}P · ${numberLabel(values['carbs']!)}C · '
      '${numberLabel(values['fat']!)}F';
}

String numberLabel(double value) => value == value.roundToDouble()
    ? value.toInt().toString()
    : value.toStringAsFixed(1);
