import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_plan_adjustment_kind.dart';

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
      {required String localId,
      required DateTime currentDate,
      MealPlanCancellation? cancellation});
}

abstract interface class MealPlanAdjustmentService {
  /// [message] is the original edit; [clarification] resolves its target/time.
  /// [kind] selects recipe replacements or strict time patches; neither saves.
  /// Context stays separate so constraints are never lost on retry.
  Future<MealPlanPreview> adjust(MealPlanPreview currentPlan, String message,
      {required String localId,
      String? clarification,
      MealPlanAdjustmentKind kind = MealPlanAdjustmentKind.recipe,
      MealPlanCancellation? cancellation});
}

/// Prevents further preparation/transport work after cancellation or timeout.
/// An already-dispatched Firebase callable cannot be aborted by the SDK.
class MealPlanCancellation {
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// Future explicit confirmation boundary; deliberately has no implementation.
abstract interface class ReviewedMealPlanDestination {
  Future<void> saveReviewedPlan(MealPlanPreview plan);
}
