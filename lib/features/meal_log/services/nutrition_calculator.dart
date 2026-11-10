import 'package:macro_time/features/meal_log/models/daily_nutrition_summary.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/models/weekly_nutrition_summary.dart';

/// Pure nutrition math, with no storage or Flutter dependencies.
class NutritionCalculator {
  const NutritionCalculator();

  /// Multiplies per-serving nutrition by the logged number of servings.
  /// NutritionValues rejects nonfinite results, including multiplication overflow.
  NutritionValues forEntry(MealEntry entry) {
    final base = entry.nutritionPerServing;
    return NutritionValues(
      calories: base.calories * entry.servings,
      protein: base.protein * entry.servings,
      carbs: base.carbs * entry.servings,
      fat: base.fat * entry.servings,
    );
  }

  /// Filters by calendar day and retains precision for display-time rounding.
  /// Duplicate IDs on the selected day are rejected to prevent double counting.
  DailyNutritionSummary forDay(DateTime date, Iterable<MealEntry> entries) {
    var calories = 0.0;
    var protein = 0.0;
    var carbs = 0.0;
    var fat = 0.0;
    final ids = <String>{};
    for (final entry in entries) {
      if (entry.date.year != date.year ||
          entry.date.month != date.month ||
          entry.date.day != date.day) {
        continue;
      }
      if (!ids.add(entry.id)) {
        throw ArgumentError('Duplicate meal entry ID: ${entry.id}');
      }
      final values = forEntry(entry);
      calories += values.calories;
      protein += values.protein;
      carbs += values.carbs;
      fat += values.fat;
    }
    return DailyNutritionSummary(
      date: date,
      entryCount: ids.length,
      totals: NutritionValues(
          calories: calories, protein: protein, carbs: carbs, fat: fat),
    );
  }

  /// Calculates nutrition for seven consecutive calendar days.
  /// The selected start date is the first day of the summary.
  WeeklyNutritionSummary forWeek(
    DateTime startDate,
    Iterable<MealEntry> entries,
  ) {
    // Remove the time so every day starts at midnight.
    final firstDay = DateTime(
      startDate.year,
      startDate.month,
      startDate.day - (startDate.weekday - DateTime.monday),
    );

    // Keep the meals available while calculating each day.
    final meals = entries.toList();

    // Calculate one daily summary for each of the seven days.
    final days = List.generate(7, (index) {
      final date = DateTime(
        firstDay.year,
        firstDay.month,
        firstDay.day + index,
      );

      return forDay(date, meals);
    });

    // Combine the seven daily summaries into one weekly summary.
    return WeeklyNutritionSummary(
      startDate: firstDay,
      days: days,
    );
  }
}
