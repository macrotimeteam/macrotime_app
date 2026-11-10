import 'package:macro_time/features/ai_coach/models/meal_preview.dart';

String _normalize(String value) => value
    .toLowerCase()
    .replaceAll('’', "'")
    .replaceAll(RegExp(r"[^a-z0-9\s']"), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Editing language only. A question remains chat even after Adjust Plan.
bool isMealPlanAdjustment(String input, MealPlanPreview? currentPlan) {
  if (currentPlan == null) return false;
  final text = _normalize(input);
  if (RegExp(
          r'\bmeal plans?\b|\bplan (?:my )?meals\b|\bday of meals\b|\b(?:two|three|four|five|six|[2-9]|1[0-2]) meals\b')
      .hasMatch(text)) {
    return false;
  }
  return RegExp(
          r"^(?:(?:please|can you|could you) )?(?:replace|swap|change|adjust|make|remove|avoid)\b|^i (?:don't|do not|dont) (?:like|want)\b")
      .hasMatch(text);
}

/// Conservative targeting, mirrored on the server. No match asks clarification.
/// For replacement commands, text after with/for is the desired replacement,
/// never another target. Explicit slots take precedence over ingredient names.
Set<String> mealAdjustmentTargets(String input, MealPlanPreview plan) {
  if (!isMealPlanAdjustment(input, plan)) return {};
  final text = _normalize(input);
  final subject = text.split(RegExp(r'\b(?:with|for)\b')).first;
  final slots = ['breakfast', 'lunch', 'dinner', 'snack']
      .where((slot) => RegExp('\\b${slot}s?\\b').hasMatch(subject))
      .toSet();
  if (slots.isNotEmpty) {
    return plan.meals
        .where((meal) => slots.contains(meal.slot))
        .map((meal) => meal.id)
        .toSet();
  }
  // Restrict ingredient matching to explicit exclusions/replacement subjects.
  final match = RegExp(
          r"^(?:(?:please|can you|could you) )?(?:(?:replace|swap|remove|avoid) (?:the )?|i (?:don't|do not|dont) (?:like|want) )(.+)$")
      .firstMatch(subject);
  if (match == null) return {};
  final terms = match.group(1)!.split(RegExp(r'\s+(?:and|or)\s+'));
  bool containsTerm(String value) => terms.any((term) =>
      term.length >= 2 &&
      RegExp('\\b${RegExp.escape(term)}\\b').hasMatch(_normalize(value)));
  return plan.meals
      .where((meal) =>
          containsTerm(meal.name) ||
          meal.ingredients.any((item) => containsTerm(item.name)))
      .map((meal) => meal.id)
      .toSet();
}
