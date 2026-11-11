import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_plan_adjustment_kind.dart';

/// Ephemeral clarification context, kept independently of chat history.
class PendingMealPlanAdjustment {
  const PendingMealPlanAdjustment(
      {required this.basePlan,
      required this.originalRequest,
      this.kind = MealPlanAdjustmentKind.recipe});
  final MealPlanAdjustmentKind kind;
  final MealPlanPreview basePlan;
  final String originalRequest;
}
