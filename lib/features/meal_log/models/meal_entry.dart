import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/models/serving_unit.dart';

/// An immutable entry. Its caller-supplied ID is retained during edits.
///
/// [date] represents the selected calendar day, not a UTC instant. Its year,
/// month, and day are preserved without timezone conversion.
class MealEntry {
  MealEntry({
    required this.id,
    required DateTime date,
    required this.category,
    this.hour,
    required this.foodName,
    required this.servingLabel,
    this.servingUnit,

    /// Optional to support meals saved before serving units existed.
    required this.servings,
    required this.nutritionPerServing,
  }) : date = DateTime(date.year, date.month, date.day) {
    if (hour != null && (hour! < 0 || hour! > 23)) {
      throw ArgumentError.value(hour, 'hour', 'Must be between 0 and 23');
    }
    if (id.trim().isEmpty) {
      throw ArgumentError.value(id, 'id', 'Must not be blank');
    }
    if (foodName.trim().isEmpty) {
      throw ArgumentError.value(foodName, 'foodName', 'Must not be blank');
    }
    if (servingLabel.trim().isEmpty) {
      throw ArgumentError.value(
          servingLabel, 'servingLabel', 'Must not be blank');
    }
    if (!servings.isFinite || servings <= 0) {
      throw ArgumentError.value(
          servings, 'servings', 'Must be finite and positive');
    }
  }

  final String id;
  final DateTime date;
  final MealCategory category;
  final int? hour;

  int get timelineHour =>
      hour ??
      switch (category) {
        MealCategory.breakfast => 8,
        MealCategory.lunch => 12,
        MealCategory.dinner => 18,
        MealCategory.snack => 15,
      };
  final String foodName;
  final String servingLabel;

  /// Stores the selected serving unit, such as grams, cups, or count.
  /// Null means the meal uses its original serving label.
  final ServingUnit? servingUnit;
  final double servings;
  final NutritionValues nutritionPerServing;

  /// Editing never changes identity. Moving an entry to another day is explicit.
  MealEntry copyWith({
    DateTime? date,
    MealCategory? category,
    int? hour,
    String? foodName,
    String? servingLabel,
    ServingUnit? servingUnit,

    /// Allows editing the meal's serving unit.
    double? servings,
    NutritionValues? nutritionPerServing,
  }) =>
      MealEntry(
        id: id,
        date: date ?? this.date,
        category: category ?? this.category,
        hour: hour ?? this.hour,
        foodName: foodName ?? this.foodName,
        servingLabel: servingLabel ?? this.servingLabel,

        /// Keep the original unit unless a different unit is provided.
        servingUnit: servingUnit ?? this.servingUnit,
        servings: servings ?? this.servings,
        nutritionPerServing: nutritionPerServing ?? this.nutritionPerServing,
      );
}
