import 'package:macro_time/features/ai_coach/models/meal_preview.dart';

/// Future Profile adapter boundary. No Profile repository is read here.
class MealPlanningContext {
  const MealPlanningContext(
      {this.calories,
      this.protein,
      this.carbs,
      this.fat,
      this.preferences = const [],
      this.allergies = const []});
  final double? calories, protein, carbs, fat;
  final List<String> preferences, allergies;
}

abstract interface class MealPlanningContextProvider {
  Future<MealPlanningContext> loadMealPlanningContext();
}

abstract interface class MealPlanService {
  Future<MealPlanPreview> generate(String message,
      {required String localId, required DateTime currentDate});
}

/// Future explicit confirmation boundary; deliberately has no implementation.
abstract interface class ReviewedMealPlanDestination {
  Future<void> saveReviewedPlan(MealPlanPreview plan);
}
