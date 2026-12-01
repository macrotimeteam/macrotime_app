import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';

/// Rebuilds the shopping quantities for the recipes saved in Meal Log.
class PlanGrocerySync {
  PlanGrocerySync({
    required Future<MealLogRepository> Function() openMeals,
    required KitchenRepository kitchen,
    required GroceryRepository grocery,
  })  : _openMeals = openMeals,
        _kitchen = kitchen,
        _grocery = grocery;

  final Future<MealLogRepository> Function() _openMeals;
  final KitchenRepository _kitchen;
  final GroceryRepository _grocery;
  Future<void> _pending = Future.value();

  Future<void> sync({DateTime? today}) {
    final result = _pending.then((_) async {
      final meals = await (await _openMeals()).loadUpcomingPlannedMeals(
        today ?? DateTime.now(),
      );
      final requirements = [
        for (final meal in meals)
          for (final ingredient in meal.details!.ingredients)
            if (_requirement(ingredient, meal.servings) case final requirement?)
              requirement,
      ];
      final kitchen = await _kitchen.readSnapshot();
      await _grocery.syncPlanDeficits(requirements, kitchen);
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  static IngredientRequirement? _requirement(
    PreviewIngredient ingredient,
    double servings,
  ) {
    final (unit, factor) = switch (ingredient.unit.trim().toLowerCase()) {
      'g' || 'gram' || 'grams' => (KitchenUnit.grams, 1.0),
      'kg' || 'kilogram' || 'kilograms' => (KitchenUnit.kilograms, 1.0),
      'oz' || 'ounce' || 'ounces' => (KitchenUnit.ounces, 1.0),
      'lb' || 'lbs' || 'pound' || 'pounds' => (KitchenUnit.pounds, 1.0),
      'ml' || 'milliliter' || 'milliliters' => (KitchenUnit.milliliters, 1.0),
      'l' || 'liter' || 'liters' => (KitchenUnit.liters, 1.0),
      'cup' || 'cups' => (KitchenUnit.milliliters, 236.588),
      'tbsp' || 'tablespoon' || 'tablespoons' => (
          KitchenUnit.milliliters,
          14.787
        ),
      'tsp' || 'teaspoon' || 'teaspoons' => (KitchenUnit.milliliters, 4.929),
      'fl oz' || 'fluid ounce' || 'fluid ounces' => (
          KitchenUnit.milliliters,
          29.574
        ),
      'count' || 'each' || 'piece' || 'pieces' || 'whole' => (
          KitchenUnit.count,
          1.0
        ),
      _ => (null, 0.0),
    };
    if (unit == null) return null;
    return IngredientRequirement(
      name: ingredient.displayName ?? ingredient.name,
      amount: ingredient.amount * servings * factor,
      unit: unit,
      foodRecordId: ingredient.fdcId == null ? null : 'fdc_${ingredient.fdcId}',
    );
  }
}

/// The meals were committed before the Grocery update failed.
class PlanGrocerySyncFailure implements Exception {
  const PlanGrocerySyncFailure();
}
