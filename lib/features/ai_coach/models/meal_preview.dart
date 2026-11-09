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
}

/// Ephemeral reviewed proposal; never a saved meal or a database record.
class MealPlanPreview {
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
}
