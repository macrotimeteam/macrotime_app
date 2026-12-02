import 'package:flutter/foundation.dart';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'package:macro_time/features/grocery/services/plan_grocery_sync.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/repositories/default_meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/profile/data/daily_tracking_repository.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';
import 'package:macro_time/features/profile/models/daily_tracking.dart';
import 'package:macro_time/features/profile/models/user_food_profile.dart';
import 'package:macro_time/features/profile/models/kitchen_equipment_preferences.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';
import 'package:macro_time/features/profile/models/schedule_block.dart';

class CoachMealLog implements ReviewedMealPlanDestination {
  CoachMealLog({
    Future<MealLogRepository> Function()? open,
    LocalProfileRepository? profile,
    DailyTrackingRepository? tracking,
    PlanGrocerySync? planGroceries,
    String userId = LocalProfileRepository.localUserId,
  })  : _open = open ?? createDefaultMealLogRepository,
        _profile = profile ?? LocalProfileRepository(),
        _tracking = tracking ?? DailyTrackingRepository.instance,
        _planGroceries = planGroceries,
        _userId = userId;

  final Future<MealLogRepository> Function() _open;
  final LocalProfileRepository _profile;
  final DailyTrackingRepository _tracking;
  final PlanGrocerySync? _planGroceries;
  bool get updatesGroceryWhenSaving => _planGroceries != null;
  final String _userId;

  Future<({Map<String, Object?> context, Map<String, MealEntry> entries})>
      readContext(Map<String, Object?> request) async {
    final now = DateTime.now();
    final day = planDate(request['currentDate'])!;
    final prompt = request['message'] as String;
    final current = request['current'] as Map?;
    final currentPlan = current?['plan'] as Map?;
    final currentMeals = currentPlan?['meals'] as List? ?? const [];
    final dates = {
      for (final meal in currentMeals.whereType<Map>())
        if (planDate(meal['date']) case final date?) date,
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
      final settings = await _profile.getConfirmedNutritionGoals(_userId);
      if (settings != null) {
        goals = MealPlanningGoals.fromJson(settings.toMap()).toJson();
      }
    } catch (_) {
      if (_userId != LocalProfileRepository.localUserId) rethrow;
      // The Coach callable can still use its existing goal fallback.
    }
    UserFoodProfile? foodProfile;
    try {
      foodProfile = await _profile.getFoodProfile(_userId);
    } catch (_) {
      if (_userId != LocalProfileRepository.localUserId) rethrow;
      // The server still has preferences remembered through Coach.
    }
    final equipment = await _profile.getKitchenEquipment(_userId);
    final schedules = await _tracking.loadSchedules();
    final scheduleDates = {
      ...dates,
      for (var offset = 8; offset <= 28; offset++) scheduleDay(day, offset),
    };
    final candidateDays = {
      ...scheduleDates,
      for (final date in scheduleDates) scheduleDay(date, -1),
    }.toList()
      ..sort();
    final workShifts = <Map<String, Object>>[];
    for (final date in candidateDays) {
      for (final schedule in schedules) {
        final shift = schedule.occurrenceOn(date);
        if (shift == null ||
            (!scheduleDates.contains(date) &&
                !scheduleDates.contains(shift.endDate))) continue;
        workShifts.add(
          schedule.kind == ScheduleKind.school
              ? {
                  'kind': 'school',
                  'date': calendarDate(shift.date),
                  'start': mealClock(shift.start),
                  'end': mealClock(shift.end),
                  'mealAccess': WorkMealAccess.none.name,
                }
              : {
                  ...shift.toCoachJson(),
                  if (schedule.mealTiming.isNotEmpty)
                    'mealTiming': schedule.mealTimingJson(),
                },
        );
      }
    }
    return (
      entries: {for (final entry in entries) entry.id: entry},
      context: {
        if (goals != null)
          'localGoals': goals
        else
          'fallbackGoals': NutritionGoals.starter.toMap(),
        if (foodProfile != null)
          'localFoodPreferences': {
            if (foodProfile.dietaryPreferencesEstablished ||
                foodProfile.dietaryPreferences.isNotEmpty)
              'dietaryPreferences': foodProfile.dietaryPreferences
                  .where((diet) => diet.length <= 120)
                  .take(30)
                  .toList(),
            'likes': foodProfile.likes
                .where((food) => food.length <= 120)
                .take(100)
                .toList(),
            'dislikes': foodProfile.dislikes
                .where((food) => food.length <= 120)
                .take(100)
                .toList(),
          },
        'currentTime': _clock(now.hour, now.minute),
        if (workShifts.isNotEmpty) 'workShifts': workShifts,
        if (equipment != null) 'localKitchenEquipment': equipment.toMap(),
        if (request['backgroundTurn'] == true)
          'localVersions': [
            for (final entry in entries)
              {'id': entry.id, 'version': MealLogRepository.entryVersion(entry)}
          ],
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
              if (entry.details?.source case final source? when !entry.planned)
                'savedSource': {
                  'name': source.name,
                  'url': source.url.toString(),
                  if (source.estimated) 'estimated': true,
                  if (source.brand case final brand?) 'brand': brand,
                },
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

  Future<void> applyKitchenEquipment(KitchenEquipmentPreferences? previous,
      KitchenEquipmentPreferences next) async {
    final current = await _profile.getKitchenEquipment(_userId);
    if (listEquals(current?.tools, next.tools)) return;
    if (!listEquals(current?.tools, previous?.tools)) {
      throw StateError('Cooking tools changed while Coach was working.');
    }
    await _profile.saveKitchenEquipment(
        _userId,
        KitchenEquipmentPreferences(
            tools: next.tools, onlyAvailable: current?.onlyAvailable ?? false));
  }

  Future<void> apply(
      Map<String, dynamic> changes, Map<String, MealEntry> expected,
      {Iterable<MealPreview> details = const [],
      Map<String, String?>? expectedVersions}) async {
    final byEntry = {
      for (final meal in details)
        if (meal.loggedEntryId != null) meal.loggedEntryId!: meal
    };
    final upserts = changes['upserts'];
    final deletes = changes['deletes'];
    if (upserts is! List ||
        deletes is! List ||
        upserts.length + deletes.length > 32 ||
        deletes.any((id) =>
            id is! String ||
            (expectedVersions == null
                ? !expected.containsKey(id)
                : !expectedVersions.containsKey(id)))) {
      throw const FormatException('Invalid Meal Log changes');
    }
    if (upserts.isEmpty && deletes.isEmpty) return;
    final repository = await _open();
    final entries = expectedVersions == null
        ? expected
        : await repository.loadByIds(expectedVersions.keys.toSet());
    await repository.applyCoachChanges(
        expected: entries,
        expectedVersions: expectedVersions,
        deletes: deletes.cast<String>(),
        upserts: [
          for (final item in upserts)
            _readEntry(planObject(item), entries, byEntry),
        ]);
  }

  MealEntry _readEntry(Map<String, dynamic> row,
      Map<String, MealEntry> expected, Map<String, MealPreview> details) {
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
    final count = planNumber(row['servings']);
    final card = details[id];
    final retained =
        sameServing && old?.planned == row['planned'] ? old?.details : null;
    final preview = retained ??
        (card == null
            ? null
            : MealPreview.fromJson({
                ...card.toJson(),
                'serving': row['serving'],
                'nutrition': card.nutrition.values
                    .map((key, amount) => MapEntry(key, amount / count)),
              }, id: card.id));
    return MealEntry(
        id: id,
        date: date,
        category: MealCategory.values.byName(planText(row['slot'], 20)),
        foodName: planText(row['name'], 160),
        servingLabel: planText(row['serving'], 120),
        hour: time == null ? null : int.parse((time as String).substring(0, 2)),
        minute: time == null ? null : int.parse((time as String).substring(3)),
        nutritionPerServing: _nutrition(values),
        servings: count,
        planned: row['planned'] as bool,
        details: preview,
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
              details: meal,
              servings: 1,
              nutritionPerServing: _nutrition(meal.nutrition)),
    ];
    final entries =
        await repository.loadForDates(proposals.map((m) => m.date).toSet());
    bool sameSlot(MealEntry a, MealEntry b) =>
        a.date == b.date && a.category == b.category;
    final existingById = {for (final entry in entries) entry.id: entry};
    final allowed = proposals
        .where((meal) =>
            !entries.any((row) => !row.planned && sameSlot(meal, row)))
        .map((meal) {
      final previous = existingById[meal.id];
      if (previous == null ||
          !previous.planned ||
          previous.foodName != meal.foodName ||
          previous.servingLabel != meal.servingLabel) return meal;
      return meal.copyWith(servings: previous.servings);
    }).toList();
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
    try {
      await _planGroceries?.sync(today: now);
    } catch (_) {
      throw const PlanGrocerySyncFailure();
    }
  }
}
