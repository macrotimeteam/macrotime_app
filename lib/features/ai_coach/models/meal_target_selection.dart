import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';

/// Server-selected review IDs, never database paths or replacement recipes.
class MealTargetSelection {
  MealTargetSelection.fromJson(Object? raw, MealPlanPreview plan) {
    final map = planObject(raw);
    if (map['schemaVersion'] != 1 ||
        map.length != 2 ||
        map.keys
            .any((key) => !['schemaVersion', 'targetMealIds'].contains(key))) {
      throw const FormatException('Invalid target selection');
    }
    final ids = planList(map['targetMealIds'], plan.meals.length).map((value) {
      final id = planText(value, 200);
      if (id != value) throw const FormatException('Invalid target ID');
      return id;
    }).toList();
    if (ids.toSet().length != ids.length ||
        ids.any((id) => !plan.meals.any((meal) => meal.id == id))) {
      throw const FormatException('Unknown or duplicate selected target');
    }
    targetIds = Set.unmodifiable(ids);
  }
  late final Set<String> targetIds;
}
