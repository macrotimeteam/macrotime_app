import 'dart:convert';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';

class PreviewIngredient {
  PreviewIngredient.fromJson(Object? raw) {
    final map = planObject(raw);
    name = planText(map['name'], 120);
    amount = planNumber(map['amount']);
    if (amount == 0) {
      throw const FormatException('Ingredient amount must be positive');
    }
    unit = planText(map['unit'], 30);
    preparation =
        map['preparation'] == null ? null : planText(map['preparation'], 120);
  }
  late final String name, unit;
  late final double amount;
  late final String? preparation;
  Map<String, Object?> toJson() => {
        'name': name,
        'amount': amount,
        'unit': unit,
        if (preparation != null) 'preparation': preparation,
      };
}

class MealPreview {
  MealPreview.fromJson(Object? raw, {required this.id}) {
    final map = planObject(raw);
    name = planText(map['name'], 160);
    slot = planText(map['slot'], 20);
    if (!['breakfast', 'lunch', 'dinner', 'snack'].contains(slot)) {
      throw const FormatException('Invalid meal slot');
    }
    date = planDate(map['date']);
    time = map['time'] == null ? null : planText(map['time'], 5);
    if (time != null &&
        !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(time!)) {
      throw const FormatException('Expected HH:mm');
    }
    serving = planText(map['serving'], 120);
    ingredients = List.unmodifiable(
        planList(map['ingredients'], 32).map(PreviewIngredient.fromJson));
    instructions = List.unmodifiable(
        planList(map['instructions'], 20).map((step) => planText(step, 1000)));
    nutrition = MealNutrition.fromJson(map['nutrition']);
  }
  final String id;
  late final String name, slot, serving;
  late final String? time;
  late final DateTime? date;
  late final List<PreviewIngredient> ingredients;
  late final List<String> instructions;
  late final MealNutrition nutrition;
  Map<String, Object?> toJson() => {
        'name': name,
        'slot': slot,
        'date': date == null ? null : calendarDate(date!),
        'time': time,
        'serving': serving,
        'ingredients': ingredients.map((item) => item.toJson()).toList(),
        'instructions': instructions,
        'nutrition': nutrition.values,
      };
}

/// Ephemeral reviewed proposal; never a saved meal or a database record.
class MealPlanPreview {
  MealPlanPreview._(this.id, List<MealPreview> items)
      : meals = List.unmodifiable(items);
  MealPlanPreview.fromJson(Object? raw, {required this.id}) {
    if (utf8.encode(jsonEncode(raw)).length > 128000) {
      throw const FormatException('Response too large');
    }
    final map = planObject(raw);
    if (map['schemaVersion'] != 1) {
      throw const FormatException('Unsupported plan version');
    }
    final items = planList(map['meals'], 12);
    meals = List.unmodifiable([
      for (var i = 0; i < items.length; i++)
        MealPreview.fromJson(items[i], id: '$id-$i'),
    ]);
  }
  final String id;
  late final List<MealPreview> meals;
  Map<String, Object?> toJson({bool includeMealIds = false}) => {
        'schemaVersion': 1,
        'meals': meals
            .map((meal) => {
                  if (includeMealIds) 'id': meal.id,
                  ...meal.toJson(),
                })
            .toList(),
      };

  /// Validate the entire replacement batch before constructing a new version.
  /// Unchanged meals are the same immutable objects, including all their IDs.
  MealPlanPreview applyReplacements(
    Object? raw, {
    required String newId,
    required Set<String> targetIds,
  }) {
    int bytes;
    try {
      bytes = utf8.encode(jsonEncode(raw)).length;
    } on JsonUnsupportedObjectError {
      throw const FormatException('Adjustment must contain finite JSON values');
    }
    if (newId == id || bytes > 128000) {
      throw const FormatException('Invalid adjustment version or size');
    }
    final root = planObject(raw);
    if (root['schemaVersion'] != 1 ||
        targetIds.isEmpty ||
        !targetIds.every((id) => meals.any((meal) => meal.id == id))) {
      throw const FormatException('Invalid adjustment targets');
    }
    final replacements = <String, MealPreview>{};
    for (final item in planList(root['replacements'], meals.length)) {
      final entry = planObject(item);
      final oldId = planText(entry['mealId'], 200);
      if (!targetIds.contains(oldId) || replacements.containsKey(oldId)) {
        throw const FormatException('Unknown or duplicate replacement ID');
      }
      final index = meals.indexWhere((meal) => meal.id == oldId);
      final previous = meals[index];
      final replacement =
          MealPreview.fromJson(entry['meal'], id: '$newId-$index');
      if (replacement.slot != previous.slot ||
          replacement.date != previous.date ||
          replacement.time != previous.time) {
        throw const FormatException('Replacement changed meal schedule');
      }
      replacements[oldId] = replacement;
    }
    if (replacements.length != targetIds.length) {
      throw const FormatException('Incomplete adjustment');
    }
    final updated = MealPlanPreview._(
        newId, meals.map((meal) => replacements[meal.id] ?? meal).toList());
    // The combined result must still satisfy the original plan size/schema limits.
    MealPlanPreview.fromJson(updated.toJson(), id: newId);
    return updated;
  }
}
