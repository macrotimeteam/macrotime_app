import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/repositories/default_meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';

class CoachMealLog implements ReviewedMealPlanDestination {
  CoachMealLog({Future<MealLogRepository> Function()? open})
      : _open = open ?? createDefaultMealLogRepository;

  final Future<MealLogRepository> Function() _open;

  Future<({Map<String, Object?> context, Map<String, MealEntry> entries})>
      readContext(Map<String, Object?> request) async {
    final now = DateTime.now();
    final day = planDate(request['currentDate'])!;
    final prompt = request['message'] as String;
    final dates = {
      for (var offset = -7; offset <= 7; offset++)
        DateTime(day.year, day.month, day.day + offset),
      for (final match in RegExp(r'\b\d{4}-\d{2}-\d{2}\b').allMatches(prompt))
        if (DateTime.tryParse(match[0]!) case final explicit?) explicit,
    };
    final entries = await (await _open()).loadForDates(dates);
    if (entries.length > 300) {
      throw StateError('There are too many meals to load for this request');
    }
    Map<String, double>? goals;
    try {
      final settings = await LocalProfileRepository()
          .getNutritionGoals(LocalProfileRepository.localUserId);
      if (settings != null) {
        goals = MealPlanningGoals.fromJson(settings.toMap()).toJson();
      }
    } catch (_) {
      // The Coach callable can still use its existing goal fallback.
    }
    return (
      entries: {for (final entry in entries) entry.id: entry},
      context: {
        if (goals != null) 'localGoals': goals,
        'currentTime': _clock(now.hour, now.minute),
        'localMeals': [
          for (final entry in entries)
            {
              'id': entry.id,
              'name': entry.foodName,
              'date': calendarDate(entry.date),
              'slot': entry.category.name,
              'time': entry.hour == null
                  ? null
                  : _clock(entry.hour!, entry.minute ?? 0),
              'planned': entry.planned,
              'serving': entry.servingLabel,
              'servings': entry.servings,
              'nutrition': {
                'calories': entry.nutritionPerServing.calories,
                'protein': entry.nutritionPerServing.protein,
                'carbs': entry.nutritionPerServing.carbs,
                'fat': entry.nutritionPerServing.fat,
              },
            }
        ],
      },
    );
  }

  String _clock(int hour, int minute) =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  Future<void> apply(
      Map<String, dynamic> changes, Map<String, MealEntry> expected) async {
    final upserts = changes['upserts'];
    final deletes = changes['deletes'];
    if (upserts is! List ||
        deletes is! List ||
        upserts.length + deletes.length > 32 ||
        deletes.any((id) => !expected.containsKey(id))) {
      throw const FormatException('Invalid Meal Log changes');
    }
    if (upserts.isEmpty && deletes.isEmpty) return;
    final repository = await _open();
    await repository.applyCoachChanges(
        expected: expected,
        deletes: deletes.cast<String>(),
        upserts: [
          for (final item in upserts) _readEntry(planObject(item), expected),
        ]);
  }

  MealEntry _readEntry(
      Map<String, dynamic> row, Map<String, MealEntry> expected) {
    final id = planText(row['id'], 200);
    final date = planDate(row['date']);
    final time = row['time'];
    if (date == null ||
        row['planned'] is! bool ||
        (time != null &&
            (time is! String ||
                !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(time)))) {
      throw const FormatException('Invalid saved meal');
    }
    final values = MealNutrition.fromJson(row['nutrition']);
    final old = expected[id];
    final sameServing =
        old?.foodName == row['name'] && old?.servingLabel == row['serving'];
    return MealEntry(
        id: id,
        date: date,
        category: MealCategory.values.byName(planText(row['slot'], 20)),
        foodName: planText(row['name'], 160),
        servingLabel: planText(row['serving'], 120),
        hour: time == null ? null : int.parse((time as String).substring(0, 2)),
        minute: time == null ? null : int.parse((time as String).substring(3)),
        nutritionPerServing: _nutrition(values),
        servings: planNumber(row['servings']),
        planned: row['planned'] as bool,
        servingUnit: sameServing ? old?.servingUnit : null,
        referenceFoodId: sameServing ? old?.referenceFoodId : null,
        servingGrams: sameServing ? old?.servingGrams : null);
  }

  NutritionValues _nutrition(MealNutrition values) => NutritionValues(
      calories: values['calories']!,
      protein: values['protein']!,
      carbs: values['carbs']!,
      fat: values['fat']!);

  @override
  Future<void> saveReviewedPlan(MealPlanPreview plan) async {
    final repository = await _open();
    final today = DateTime.now();
    final now = DateTime(today.year, today.month, today.day);
    final proposals = [
      for (final meal in plan.meals)
        if (meal.loggedEntryId == null)
          MealEntry(
              id: 'plan-${meal.id}',
              date: meal.date ?? now,
              category: MealCategory.values.byName(meal.slot),
              hour: meal.time == null
                  ? null
                  : int.parse(meal.time!.substring(0, 2)),
              minute:
                  meal.time == null ? null : int.parse(meal.time!.substring(3)),
              foodName: meal.name,
              servingLabel: meal.serving,
              planned: true,
              servings: 1,
              nutritionPerServing: _nutrition(meal.nutrition)),
    ];
    final entries =
        await repository.loadForDates(proposals.map((m) => m.date).toSet());
    bool sameSlot(MealEntry a, MealEntry b) =>
        a.date == b.date && a.category == b.category;
    final allowed = proposals
        .where((meal) =>
            !entries.any((row) => !row.planned && sameSlot(meal, row)))
        .toList();
    await repository.applyCoachChanges(
        expected: {for (final row in entries) row.id: row},
        upserts: allowed,
        avoidConsumedSlots: true,
        deletes: [
          for (final row in entries)
            if (row.planned &&
                allowed
                    .any((meal) => meal.id != row.id && sameSlot(meal, row)) &&
                !allowed.any((meal) => meal.id == row.id))
              row.id
        ]);
  }
}
