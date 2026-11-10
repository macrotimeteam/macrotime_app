import 'package:macro_time/features/ai_coach/models/meal_preview.dart';

/// Ephemeral clarification context, kept independently of chat history.
class PendingMealPlanAdjustment {
  const PendingMealPlanAdjustment(
      {required this.basePlan, required this.originalRequest});
  final MealPlanPreview basePlan;
  final String originalRequest;
}
