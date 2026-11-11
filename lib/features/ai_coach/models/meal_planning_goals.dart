import 'package:macro_time/features/ai_coach/models/plan_validation.dart';

/// Planning inputs, not personalized health advice. Defaults live ONLY here;
/// the server requires and validates supplied goals rather than duplicating them.
class MealPlanningGoals {
  const MealPlanningGoals(
      {required this.calories,
      required this.protein,
      required this.carbs,
      required this.fat});
  static const temporaryDefaults =
      MealPlanningGoals(calories: 2000, protein: 150, carbs: 200, fat: 67);
  factory MealPlanningGoals.fromJson(Object? raw) {
    final map = planObject(raw);
    if (map.keys.length != 4 ||
        map.keys.any(
            (key) => !['calories', 'protein', 'carbs', 'fat'].contains(key))) {
      throw const FormatException('Expected four planning goals');
    }
    final calories = planNumber(map['calories'], maximum: 10000);
    final protein = planNumber(map['protein'], maximum: 500);
    final carbs = planNumber(map['carbs'], maximum: 1500);
    final fat = planNumber(map['fat'], maximum: 500);
    if (calories < 500 || protein < 1 || carbs < 1 || fat < 1) {
      throw const FormatException('Invalid planning goals');
    }
    return MealPlanningGoals(
        calories: calories, protein: protein, carbs: carbs, fat: fat);
  }
  final double calories, protein, carbs, fat;
  Map<String, double> toJson() =>
      {'calories': calories, 'protein': protein, 'carbs': carbs, 'fat': fat};
}
