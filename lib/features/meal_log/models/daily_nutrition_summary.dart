import 'package:macro_time/features/meal_log/models/nutrition_values.dart';

/// Meal Log's read-only daily contract for future Dashboard and AI consumers.
/// Totals cover logged entries only; they are not goals or a complete diet.
class DailyNutritionSummary {
  DailyNutritionSummary({
    required DateTime date,
    required this.entryCount,
    required this.totals,
  }) : date = DateTime(date.year, date.month, date.day) {
    if (entryCount < 0) {
      throw ArgumentError.value(
          entryCount, 'entryCount', 'Must be nonnegative');
    }
  }

  final DateTime date;
  final int entryCount;
  final NutritionValues totals;

  double get calories => totals.calories;
  double get protein => totals.protein;
  double get carbs => totals.carbs;
  double get fat => totals.fat;
}
