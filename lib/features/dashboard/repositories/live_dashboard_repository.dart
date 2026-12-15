import 'dart:async';

import 'package:macro_time/features/dashboard/models/dashboard_summary.dart';
import 'package:macro_time/features/dashboard/repositories/dashboard_repository.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/services/nutrition_calculator.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';

class LiveDashboardRepository implements DashboardRepository {
  LiveDashboardRepository({
    required this.openMeals,
    required this.profile,
    required this.userId,
  });

  final FutureOr<MealLogRepository> Function() openMeals;
  final LocalProfileRepository profile;
  final String userId;

  static const _calculator = NutritionCalculator();

  Future<void> markMealEaten(String id) async =>
      (await openMeals()).markEaten(id);

  @override
  Future<DashboardSummary> load(DateTime date) async {
    final day = DateTime(date.year, date.month, date.day);
    final monday = day.day - day.weekday + DateTime.monday;
    final dates = List.generate(
      7,
      (index) => DateTime(day.year, day.month, monday + index),
    );
    final meals = await openMeals();
    final entries = await meals.loadForDates(dates);
    final goal = await profile.getConfirmedNutritionGoals(userId);
    final planned = entries.where((entry) => entry.planned).toList();
    final consumed = entries.where((entry) => !entry.planned).toList();
    final totals = _calculator.forDay(day, consumed).totals;
    final projected = planned.any((entry) => entry.date == day)
        ? _calculator.forDay(day, planned).totals
        : null;
    final todaysEntries = entries.where((entry) => entry.date == day).toList()
      ..sort((a, b) {
        final aMinutes = (a.hour ?? 24) * 60 + (a.minute ?? 0);
        final bMinutes = (b.hour ?? 24) * 60 + (b.minute ?? 0);
        final order = aMinutes.compareTo(bMinutes);
        return order != 0 ? order : a.id.compareTo(b.id);
      });
    return DashboardSummary(
      date: day,
      energy: NutrientSummary(
        'Calories',
        totals.calories.round(),
        goal?.calories.round(),
        'kcal',
        planned: projected?.calories.round(),
      ),
      macros: [
        NutrientSummary(
          'Protein',
          totals.protein.round(),
          goal?.protein.round(),
          'g',
          planned: projected?.protein.round(),
        ),
        NutrientSummary(
          'Carbs',
          totals.carbs.round(),
          goal?.carbs.round(),
          'g',
          planned: projected?.carbs.round(),
        ),
        NutrientSummary('Fat', totals.fat.round(), goal?.fat.round(), 'g',
            planned: projected?.fat.round()),
      ],
      meals: [
        for (final entry in todaysEntries)
          if (!entry.planned) _mealSummary(entry),
      ],
      plannedMeals: [
        for (final entry in todaysEntries)
          if (entry.planned) _mealSummary(entry),
      ],
      week: [
        for (final date in dates)
          DayActivity(
            date,
            _calculator.forDay(date, consumed).totals.calories.round(),
            plannedCalories:
                _calculator.forDay(date, planned).totals.calories.round(),
          ),
      ],
    );
  }

  MealSummary _mealSummary(MealEntry entry) {
    final nutrition = _calculator.forEntry(entry);

    return MealSummary(
      entryId: entry.id,
      name: entry.foodName,
      time: _timeLabel(entry),
      portion: entry.servings == 1
          ? entry.servingLabel
          : '${_number(entry.servings)} × ${entry.servingLabel}',
      calories: nutrition.calories.round(),
      description: entry.planned
          ? 'Planned meal; not included in consumed totals.'
          : 'Logged meal.',
    );
  }

  String _timeLabel(MealEntry entry) {
    final hour = entry.hour;
    final minute = entry.minute;

    if (hour == null || minute == null) {
      return 'Time unknown';
    }

    final displayHour = hour % 12 == 0 ? 12 : hour % 12;
    final minuteText = minute.toString().padLeft(2, '0');

    return '$displayHour:$minuteText ${hour < 12 ? 'AM' : 'PM'}';
  }
}

String _number(double value) {
  if (value == value.roundToDouble()) {
    return value.toInt().toString();
  }

  return value.toString();
}
