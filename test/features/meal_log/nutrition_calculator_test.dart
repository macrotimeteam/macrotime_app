import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/meal_log/models/daily_nutrition_summary.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/services/nutrition_calculator.dart';

void main() {
  const calculator = NutritionCalculator();
  final day = DateTime(2026, 10, 11);

  MealEntry entry(String id,
          {DateTime? date,
          double servings = 1,
          MealCategory category = MealCategory.breakfast}) =>
      MealEntry(
        id: id,
        date: date ?? day,
        category: category,
        foodName: 'Example food',
        servingLabel: '1 cup',
        servings: servings,
        nutritionPerServing: NutritionValues(
            calories: 123.45, protein: 7.5, carbs: 12.25, fat: 3.1),
      );

  test('fractional servings scale all nutrients without premature rounding',
      () {
    final result = calculator.forEntry(entry('a', servings: 0.5));
    expect(result.calories, closeTo(61.725, 1e-10));
    expect(result.protein, 3.75);
    expect(result.carbs, 6.125);
    expect(result.fat, closeTo(1.55, 1e-10));
  });

  test('daily totals sum every category and exclude other calendar days', () {
    final result = calculator.forDay(day, [
      for (final category in MealCategory.values)
        entry(category.name, category: category),
      entry('other', date: DateTime(2026, 10, 12)),
      entry('other-month', date: DateTime(2026, 9, 11)),
      entry('other-year', date: DateTime(2025, 10, 11)),
    ]);
    expect(result.entryCount, 4);
    expect(result.date, day);
    expect(result.calories, closeTo(493.8, 1e-10));
    expect(result.protein, 30);
    expect(result.carbs, 49);
    expect(result.fat, closeTo(12.4, 1e-10));
  });

  test('empty day returns zero logged nutrition', () {
    final result = calculator.forDay(day, []);
    expect(result.entryCount, 0);
    expect([result.calories, result.protein, result.carbs, result.fat],
        [0, 0, 0, 0]);
  });

  test('calendar dates preserve supplied UTC day without conversion', () {
    final source = DateTime.utc(2026, 10, 11, 23, 59);
    final item = entry('a', date: source);
    expect(item.date, day);
    expect(calculator.forDay(source, [item]).entryCount, 1);
  });

  test('edits preserve stable identity and leave the original unchanged', () {
    final original = entry('stable-id');
    final edited = original.copyWith(
        foodName: 'Edited food',
        servings: 2,
        category: MealCategory.dinner,
        date: DateTime(2026, 10, 12));
    expect(edited.id, original.id);
    expect(edited.foodName, 'Edited food');
    expect(edited.category, MealCategory.dinner);
    expect(edited.date, DateTime(2026, 10, 12));
    expect(edited.nutritionPerServing, same(original.nutritionPerServing));
    expect(original.foodName, 'Example food');
    expect(original.servings, 1);
    expect(original.date, day);
  });

  test('identical food names with distinct IDs count separately', () {
    expect(calculator.forDay(day, [entry('a'), entry('b')]).entryCount, 2);
  });

  test('duplicate IDs are rejected instead of double counted', () {
    expect(() => calculator.forDay(day, [entry('a'), entry('a')]),
        throwsArgumentError);
  });

  test('invalid portions and blank identity are rejected at runtime', () {
    for (final servings in [0.0, -1.0, double.nan, double.infinity]) {
      expect(() => entry('a', servings: servings), throwsArgumentError);
    }
    expect(() => entry('   '), throwsArgumentError);
    expect(() => entry('a').copyWith(foodName: ' '), throwsArgumentError);
    expect(() => entry('a').copyWith(servingLabel: ''), throwsArgumentError);
  });

  test('each nutrient rejects negative and nonfinite values', () {
    for (final invalid in [-1.0, double.nan, double.infinity]) {
      for (var index = 0; index < 4; index++) {
        final values = [0.0, 0.0, 0.0, 0.0];
        values[index] = invalid;
        expect(
            () => NutritionValues(
                calories: values[0],
                protein: values[1],
                carbs: values[2],
                fat: values[3]),
            throwsArgumentError);
      }
    }
  });

  test('overflow cannot produce a nonfinite summary', () {
    final large = entry('a').copyWith(
        nutritionPerServing: NutritionValues(
            calories: double.maxFinite, protein: 0, carbs: 0, fat: 0));
    expect(() => calculator.forEntry(large.copyWith(servings: 2)),
        throwsArgumentError);
    expect(
        () => calculator.forDay(day, [
              large,
              MealEntry(
                  id: 'b',
                  date: day,
                  category: MealCategory.snack,
                  foodName: 'Other',
                  servingLabel: 'cup',
                  servings: 1,
                  nutritionPerServing: large.nutritionPerServing)
            ]),
        throwsArgumentError);
  });

  test('summary rejects negative entry counts', () {
    expect(
        () => DailyNutritionSummary(
            date: day,
            entryCount: -1,
            totals: NutritionValues(calories: 0, protein: 0, carbs: 0, fat: 0)),
        throwsArgumentError);
  });
    test('weekly summary includes seven days and excludes other days', () {
    final start = DateTime(2026, 10, 12);

    // Create meals on the first and last days of the week.
    final meals = [
      entry('monday', date: DateTime(2026, 10, 12)),
      entry('sunday', date: DateTime(2026, 10, 18)),

      // This meal is outside the selected week.
      entry('outside', date: DateTime(2026, 10, 19)),
    ];

    final result = calculator.forWeek(start, meals);

    // A weekly summary always contains seven daily summaries.
    expect(result.days.length, 7);

    // Only the two meals within the week should count.
    expect(result.entryCount, 2);
    expect(result.calories, closeTo(246.9, 1e-10));
    expect(result.protein, 15);
    expect(result.carbs, 24.5);
    expect(result.fat, closeTo(6.2, 1e-10));

    // Check that the selected week starts on the correct date.
    expect(result.startDate, start);
  });
}
