import 'package:macro_time/features/ai_coach/models/meal_preview.dart';

String _normalize(String value) => value
    .toLowerCase()
    .replaceAll('’', "'")
    .replaceAll(RegExp(r"[^a-z0-9\s']"), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Explicit recipe edits. Other active-session messages clarify in controller.
bool isMealPlanAdjustment(String input, MealPlanPreview? currentPlan) {
  if (currentPlan == null) return false;
  final text = _normalize(input);
  if (RegExp(
          r'\bmeal plans?\b|\bplan (?:my )?meals\b|\bday of meals\b|\b(?:two|three|four|five|six|[2-9]|1[0-2]) meals\b')
      .hasMatch(text)) {
    return false;
  }
  return RegExp(
          r"^(?:(?:please|can you|could you) )?(?:replace|swap|change|adjust|make|remove|avoid)\b|^i (?:don't|do not|dont) (?:like|want)\b|^(?:more|less|higher|lower) (?:protein|carbs|fat|calories)\b")
      .hasMatch(text);
}

/// Exact targeting, mirrored on the server. Unresolved clear food exclusions
/// may use constrained backend selection; vague references still clarify.
/// For replacement commands, text after with/for is the desired replacement,
/// never another target. Explicit slots take precedence over ingredient names.
Set<String> mealAdjustmentTargets(String input, MealPlanPreview plan,
    {String? clarification}) {
  if (!isMealPlanAdjustment(input, plan)) return {};
  if (clarification != null) {
    return mealClarificationTargets(clarification, plan);
  }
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

/// Generic language filtering only, never a food/category taxonomy. A selector
/// can return no confident match; that resumes the existing clarification flow.
bool canSelectMealTargetsSemantically(String input, MealPlanPreview plan,
    {String? clarification}) {
  if (clarification != null || !isMealPlanAdjustment(input, plan)) return false;
  final match = RegExp(
          r"^(?:(?:please|can you|could you) )?(?:(?:avoid|remove) (?:the )?|i (?:don't|do not|dont) (?:like|want) )(.+)$")
      .firstMatch(_normalize(input));
  if (match == null) return false;
  const vague = {
    'the',
    'my',
    'that',
    'this',
    'it',
    'those',
    'these',
    'them',
    'one',
    'some',
    'food',
    'foods',
    'meal',
    'meals',
    'dish',
    'dishes',
    'stuff',
    'anything',
    'something',
    'everything',
    'any',
    'please',
  };
  return match[1]!
      .split(' ')
      .any((word) => word.length >= 2 && !vague.contains(word));
}

bool abandonsMealAdjustment(String input) => RegExp(
        r'^(?:never mind|nevermind|cancel(?: that| the adjustment)?|forget it|stop(?: that)?)(?: please)?$')
    .hasMatch(_normalize(input));

bool isMealAdjustmentQuestion(String input) {
  final text = _normalize(input);
  final question = RegExp(
          r'^(?:what|how|why|who|when|where|which|is|are|does|do|can|could|should|would|will)\b')
      .hasMatch(text);
  final choosingMeal =
      RegExp(r'^(?:what about|how about|do you mean|did you mean)\b')
          .hasMatch(text);
  final askingNutrition = RegExp(
          r'\b(?:protein|calories|nutrition|nutrients|fiber|healthy|vitamins)\b')
      .hasMatch(text);
  return question && (!choosingMeal || askingNutrition);
}

// Generic language/serving words, not a food taxonomy. Mirrored server-side.
const _clarificationWeakWords = {
  'obviously',
  'what',
  'how',
  'about',
  'mean',
  'did',
  'the',
  'meal',
  'meals',
  'dish',
  'dishes',
  'my',
  'this',
  'that',
  'one',
  'some',
  'please',
  'with',
  'and',
  'for',
  'from',
  'you',
  'can',
  'could',
  'adjust',
  'change',
  'replace',
  'swap',
  'remove',
  'avoid',
  'make',
  'food',
  'recipe',
  'bowl',
  'plate',
  'higher',
  'lower',
  'protein',
  'calorie',
  'calories',
  'healthy',
  'healthier',
  'vegetarian',
  'savory',
};

/// Exact whole-token matches, never spelling distance or guessed categories.
/// Slot + food narrows together. Conflicting equally strong matches ask again;
/// repeated matches for the same food can safely identify multiple meals.
Set<String> mealClarificationTargets(String input, MealPlanPreview plan) {
  final tokens = _normalize(input).split(' ').toSet();
  final slots = {'breakfast', 'lunch', 'dinner', 'snack'}.intersection(tokens);
  final foods = tokens
      .where((word) =>
          word.length >= 3 &&
          !slots.contains(word) &&
          !_clarificationWeakWords.contains(word))
      .toSet();
  final candidates =
      plan.meals.where((meal) => slots.isEmpty || slots.contains(meal.slot));
  if (foods.isEmpty) {
    return slots.isEmpty ? {} : candidates.map((meal) => meal.id).toSet();
  }
  final matches = <String, Set<String>>{};
  var bestScore = 0;
  for (final meal in candidates) {
    final words = _normalize(
            [meal.name, ...meal.ingredients.map((item) => item.name)].join(' '))
        .split(' ')
        .toSet();
    final found = foods.intersection(words);
    if (found.isEmpty || found.length < bestScore) continue;
    if (found.length > bestScore) {
      matches.clear();
      bestScore = found.length;
    }
    matches[meal.id] = found;
  }
  final signatures =
      matches.values.map((words) => (words.toList()..sort()).join(' ')).toSet();
  return signatures.length == 1 ? matches.keys.toSet() : {};
}
