import 'dart:async';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/models/meal_plan_adjustment_kind.dart';

/// Future Profile adapter boundary. No Profile repository is read here.
class MealPlanningContext {
  const MealPlanningContext(
      {this.goals = MealPlanningGoals.temporaryDefaults,
      this.temporaryGoals = true,
      this.preferences = const [],
      this.allergies = const []});
  final MealPlanningGoals goals;
  final bool temporaryGoals;
  final List<String> preferences, allergies;
}

abstract interface class MealPlanningContextProvider {
  FutureOr<MealPlanningContext> loadMealPlanningContext();
}

class DefaultMealPlanningContextProvider
    implements MealPlanningContextProvider {
  const DefaultMealPlanningContextProvider();
  @override
  MealPlanningContext loadMealPlanningContext() => const MealPlanningContext();
}

abstract interface class MealPlanService {
  Future<MealPlanPreview> generate(String message,
      {required String localId,
      required DateTime currentDate,
      MealPlanningContext? context,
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

/// A validated no-match selection is conversation, not a failed/partial edit.
class MealPlanClarification implements Exception {
  const MealPlanClarification();
  String get question =>
      "I couldn't confidently identify the food to avoid. Which meal should I change?";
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
