import 'package:macro_time/features/ai_coach/models/meal_preview.dart';

enum CoachRole { user, assistant }

enum CoachMessageState { pending, complete, failed }

class CoachMessage {
  const CoachMessage(
      {required this.id,
      required this.role,
      required this.text,
      this.plan,
      this.loggedMeals = const [],
      this.state = CoachMessageState.complete});
  final MealPlanPreview? plan;
  final List<MealPreview> loggedMeals;
  final int id;
  final CoachRole role;
  final String text;
  final CoachMessageState state;

  bool showsLoggedMealInPlan(MealPreview meal) =>
      plan?.meals.any(
          (item) => item.loggedEntryId != null && item.sharesMealTime(meal)) ??
      false;
}
