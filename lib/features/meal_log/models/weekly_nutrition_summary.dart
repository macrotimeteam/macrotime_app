import 'package:macro_time/features/meal_log/models/daily_nutrition_summary.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';

/// Stores the nutrition summary for seven consecutive days.
class WeeklyNutritionSummary {
  WeeklyNutritionSummary({
  required this.startDate,
  required List<DailyNutritionSummary> days,
  }) {
    // A weekly summary must contain exactly seven days.
    if (days.length != 7) {
      throw ArgumentError('A weekly summary must contain seven days.');
    }

   // Store an immutable copy of the seven daily summaries.
    this.days = List.unmodifiable(days);

    // Combine the nutrition totals from all seven days.
    var calories = 0.0;
    var protein = 0.0;
    var carbs = 0.0;
    var fat = 0.0;

    for (final day in days) {
      calories += day.calories;
      protein += day.protein;
      carbs += day.carbs;
      fat += day.fat;
    }

    totals = NutritionValues(
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
    );
  }

  /// First day of the selected week.
  final DateTime startDate;

  /// Individual daily summaries for the week.
  late final List<DailyNutritionSummary> days;

  /// Combined nutrition totals for all seven days.
  late final NutritionValues totals;

  /// Total number of meals logged during the week.
  int get entryCount =>
      days.fold(0, (total, day) => total + day.entryCount);

  double get calories => totals.calories;
  double get protein => totals.protein;
  double get carbs => totals.carbs;
  double get fat => totals.fat;
}