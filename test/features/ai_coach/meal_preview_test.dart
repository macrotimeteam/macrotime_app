import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/services/meal_planning_intent.dart';

Map<String, dynamic> planFixture() =>
    jsonDecode(File('test/features/ai_coach/fixtures/meal_plan_preview.json')
        .readAsStringSync()) as Map<String, dynamic>;

MealPlanPreview previewFixture() =>
    MealPlanPreview.fromJson(planFixture(), id: 'test-plan');

void main() {
  test('parses recipes, ordered steps, exact local dates and stable local ids',
      () {
    final plan = previewFixture();
    expect(plan.meals.length, 2);
    expect(plan.meals.map((meal) => meal.id), ['test-plan-0', 'test-plan-1']);
    expect(previewFixture().meals.first.id, plan.meals.first.id);
    expect(plan.meals.first.date, DateTime(2026, 11, 10));
    expect(plan.meals.first.time, '08:00');
    expect(plan.meals.first.serving, '1 bowl');
    expect(plan.meals.first.ingredients.first.preparation, 'plain');
    expect(plan.meals.first.instructions,
        ['Spoon the yogurt into a bowl.', 'Top with blueberries and serve.']);
    expect(() => plan.meals.clear(), throwsUnsupportedError);
    expect(() => plan.meals.first.ingredients.clear(), throwsUnsupportedError);
    expect(() => plan.meals.first.instructions.clear(), throwsUnsupportedError);
  });

  test('unknown optional nutrients remain unknown while known zero survives',
      () {
    final nutrition = MealNutrition.fromJson({
      'calories': 0,
      'protein': 0,
      'carbs': 0,
      'fat': 0,
      'sodium': 0,
      'fiber': null
    });
    expect(nutrition['sodium'], 0);
    expect(nutrition['fiber'], isNull);
    expect(nutrition['iron'], isNull);
    expect(nutrition.values.containsKey('fiber'), isFalse);
    expect(() => nutrition.values['fiber'] = 0, throwsUnsupportedError);
  });

  for (final macro in MealNutrition.macros) {
    test(
        'required $macro cannot be omitted, null, coerced, negative or nonfinite',
        () {
      for (final invalid in [
        null,
        '12',
        true,
        -1,
        double.nan,
        double.infinity,
        100001
      ]) {
        expect(
            () => MealNutrition.fromJson({
                  'calories': 430,
                  'protein': 35,
                  'carbs': 46,
                  'fat': 12,
                  macro: invalid
                }),
            throwsFormatException);
      }
      final values = <String, dynamic>{
        'calories': 430,
        'protein': 35,
        'carbs': 46,
        'fat': 12
      }..remove(macro);
      expect(() => MealNutrition.fromJson(values), throwsFormatException);
    });
  }
  test('optional nutrition also rejects invalid numbers and unknown keys', () {
    for (final value in [-1, '3', double.infinity, double.nan, true, 100001]) {
      expect(
          () => MealNutrition.fromJson({
                'calories': 1,
                'protein': 1,
                'carbs': 1,
                'fat': 1,
                'sodium': value
              }),
          throwsFormatException);
    }
    expect(
        () => MealNutrition.fromJson(
            {'calories': 1, 'protein': 1, 'carbs': 1, 'fat': 1, 'mystery': 5}),
        throwsFormatException);
  });

  final mutations = <String, void Function(Map<String, dynamic>)>{
    'missing meals': (root) => root.remove('meals'),
    'empty meals': (root) => root['meals'] = [],
    'too many meals': (root) =>
        root['meals'] = List.filled(13, root['meals'][0]),
    'old version': (root) => root['schemaVersion'] = 2,
    'non-object meal': (root) => root['meals'][0] = 'meal',
    'invalid date rollover': (root) => root['meals'][0]['date'] = '2026-02-30',
    'time has no valid hours': (root) => root['meals'][0]['time'] = '24:00',
    'invalid slot': (root) => root['meals'][0]['slot'] = 'delete',
    'blank name': (root) => root['meals'][0]['name'] = ' ',
    'long name': (root) => root['meals'][0]['name'] = 'x' * 161,
    'missing serving': (root) => root['meals'][0].remove('serving'),
    'no ingredients': (root) => root['meals'][0]['ingredients'] = [],
    'too many ingredients': (root) => root['meals'][0]['ingredients'] =
        List.filled(33, root['meals'][0]['ingredients'][0]),
    'zero ingredient': (root) =>
        root['meals'][0]['ingredients'][0]['amount'] = 0,
    'negative ingredient': (root) =>
        root['meals'][0]['ingredients'][0]['amount'] = -2,
    'coerced ingredient': (root) =>
        root['meals'][0]['ingredients'][0]['amount'] = '200',
    'invalid ingredient name': (root) =>
        root['meals'][0]['ingredients'][0]['name'] = '',
    'missing unit': (root) => root['meals'][0]['ingredients'][0].remove('unit'),
    'long preparation': (root) =>
        root['meals'][0]['ingredients'][0]['preparation'] = 'x' * 121,
    'prose instructions': (root) =>
        root['meals'][0]['instructions'] = 'Do this and then that',
    'empty instructions': (root) => root['meals'][0]['instructions'] = [],
    'too many instructions': (root) =>
        root['meals'][0]['instructions'] = List.filled(21, 'Step'),
    'long instruction': (root) =>
        root['meals'][0]['instructions'] = ['x' * 1001],
    'blank instruction': (root) => root['meals'][0]['instructions'] = [' '],
    'wrong instruction type': (root) => root['meals'][0]['instructions'] = [1],
    'oversized response': (root) => root['extra'] = 'x' * 128001,
  };
  for (final entry in mutations.entries) {
    test('plan rejects ${entry.key}', () {
      final root = planFixture();
      entry.value(root);
      expect(() => MealPlanPreview.fromJson(root, id: 'bad'),
          throwsFormatException);
    });
  }
  test('accepts optional date/time and maximum list lengths', () {
    final root = planFixture();
    final meal = root['meals'][0];
    meal.remove('date');
    meal['time'] = null;
    meal['ingredients'] = List.filled(32, meal['ingredients'][0]);
    meal['instructions'] = List.filled(20, 'Step');
    root['meals'] = List.filled(12, meal);
    final plan = MealPlanPreview.fromJson(root, id: 'max');
    expect(plan.meals.length, 12);
    expect(plan.meals.first.date, isNull);
    expect(plan.meals.first.time, isNull);
  });
  for (final raw in [null, [], 'some prose', 42]) {
    test('rejects non-object response $raw', () {
      expect(() => MealPlanPreview.fromJson(raw, id: 'bad'),
          throwsFormatException);
    });
  }
  for (final message in [
    'make me a meal plan for tomorrow',
    'plan my meals today',
    'give me breakfast lunch and dinner',
    'build me a high protein day of meals',
    'Can you create a meal plan?',
    'please plan my meals for Monday',
    'suggest breakfast and lunch',
    'give me three meals',
    'make me 3 meals for tomorrow'
  ]) {
    test('recognizes planning: $message',
        () => expect(isMealPlanningRequest(message), isTrue));
  }
  for (final message in [
    'how much protein should I eat?',
    'is salmon healthy?',
    'what is fiber?',
    'what is a meal plan?',
    'give me a source of protein',
    'can I eat breakfast for dinner?',
    'I plan to eat salmon',
    "don't make a meal plan",
    'do not plan my meals',
    'stop planning',
    ''
  ]) {
    test('keeps ordinary chat: $message',
        () => expect(isMealPlanningRequest(message), isFalse));
  }
  for (final message in [
    'plan my meals today',
    'Can you make me a meal plan?',
    'I need meals for Monday',
    'Make a new plan for Monday using my pantry',
    'Plan meals for next week'
  ]) {
    test('clear new draft gets immediate choice: $message', () {
      expect(isClearNewPlanRequest(message, hasCurrentPlan: false), isTrue);
      expect(isClearNewPlanRequest(message, hasCurrentPlan: true), isTrue);
    });
  }
  test('single new meal gets choice only without an active plan', () {
    expect(isClearNewPlanRequest('plan lunch today', hasCurrentPlan: false),
        isTrue);
    expect(isClearNewPlanRequest('plan lunch today', hasCurrentPlan: true),
        isFalse);
  });
  for (final message in [
    'Move lunch to 1:30',
    'Reduce my carbs',
    'Change dinner',
    'Make this meal vegetarian',
    'How do I make a meal plan?',
    'Do not plan my meals'
  ]) {
    test(
        'active edit or question does not get a planning choice: $message',
        () => expect(
            isClearNewPlanRequest(message, hasCurrentPlan: true), isFalse));
  }
}
