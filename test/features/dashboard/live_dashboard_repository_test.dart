import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/dashboard/repositories/live_dashboard_repository.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/memory_meal_log_storage.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';

class TestProfileRepository extends LocalProfileRepository {
  NutritionGoals? goals;
  String? requestedUser;

  @override
  Future<NutritionGoals?> getConfirmedNutritionGoals(String userId) async {
    requestedUser = userId;
    return goals;
  }
}

class RecordingMealRepository extends MealLogRepository {
  RecordingMealRepository() : super(MemoryMealLogStorage());

  int loads = 0;
  List<DateTime> requestedDates = [];

  @override
  Future<List<MealEntry>> loadForDates(Iterable<DateTime> dates) {
    loads++;
    requestedDates = dates.toList();
    return super.loadForDates(requestedDates);
  }
}

MealEntry entry(
  String id,
  DateTime date, {
  double servings = 1,
  bool planned = false,
}) {
  return MealEntry(
    id: id,
    date: date,
    category: MealCategory.lunch,
    foodName: 'Test rice bowl',
    servingLabel: '1 bowl',
    servings: servings,
    planned: planned,
    nutritionPerServing: NutritionValues(
      calories: 200,
      protein: 10,
      carbs: 30,
      fat: 4,
    ),
  );
}

void main() {
  test('scales servings and keeps planned and logged nutrition separate', () async {
    final meals = RecordingMealRepository();
    final profile = TestProfileRepository();
    profile.goals = NutritionGoals(
        calories: 250,
        protein: 50,
        carbs: 100,
        fat: 40,
      );

    final day = DateTime(2026, 3, 1);

    await meals.addBatch([
      entry('logged', day, servings: 1.5),
      entry('planned', day, servings: 4, planned: true),
      entry('yesterday', DateTime(2026, 2, 28)),
    ]);

    final repository = LiveDashboardRepository(
      openMeals: () => meals,
      profile: profile,
      userId: 'account-a',
    );

    final result = await repository.load(day);

    expect(meals.loads, 1);
    expect(meals.requestedDates.length, 7);
    expect(meals.requestedDates.first, DateTime(2026, 2, 23));
    expect(meals.requestedDates.last, day);
    expect(profile.requestedUser, 'account-a');

    expect(result.energy.amount, 300);
    expect(result.energy.planned, 800);
    expect(result.energy.remainingAfterPlan, -850);
    expect(result.energy.remaining, -50);
    expect(result.energy.progress, 1.0);
    expect(result.macros.map((item) => item.amount), [15, 45, 6]);

    expect(result.meals.single.portion, '1.5 × 1 bowl');
    expect(result.plannedMeals.length, 1);
    expect(result.week[result.week.length - 2].calories, 200);
    expect(result.week.last.calories, 300);
    expect(result.week.last.plannedCalories, 800);
  });

  test('reloads new Profile goals and future plans within the selected week',
      () async {
    final meals = RecordingMealRepository();
    final profile = TestProfileRepository();
    final repository = LiveDashboardRepository(
      openMeals: () => meals,
      profile: profile,
      userId: 'account-a',
    );
    final wednesday = DateTime(2026, 3, 4);
    final friday = DateTime(2026, 3, 6);
    expect((await repository.load(wednesday)).energy.goal, isNull);

    profile.goals =
        NutritionGoals(calories: 2100, protein: 150, carbs: 215, fat: 70);
    await meals.addBatch([entry('future', friday, planned: true)]);
    final summary = await repository.load(wednesday);

    expect(summary.energy.goal, 2100);
    expect(summary.macros.map((nutrient) => nutrient.goal), [150, 215, 70]);
    expect(summary.week.first.date, DateTime(2026, 3, 2));
    expect(summary.week.last.date, DateTime(2026, 3, 8));
    final future = summary.week.singleWhere((day) => day.date == friday);
    expect(future.calories, 0);
    expect(future.plannedCalories, 200);
  });

  test('empty day has zero totals and no invented goals', () async {
    final repository = LiveDashboardRepository(
      openMeals: RecordingMealRepository.new,
      profile: TestProfileRepository(),
      userId: 'account-b',
    );

    final result = await repository.load(DateTime(2026, 3, 1));

    expect(result.energy.amount, 0);
    expect(result.energy.goal, isNull);
    expect(result.energy.remaining, isNull);
    expect(result.energy.progress, isNull);
    expect(result.meals, isEmpty);
    expect(result.week.every((day) => day.calories == 0), isTrue);
  });
}