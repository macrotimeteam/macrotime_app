import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';

void main() {
  test('nutrition goals stores values correctly', () {
    NutritionGoals goals = NutritionGoals(
      calories: 2200,
      protein: 180,
      carbs: 220,
      fat: 70,
    );

    expect(goals.calories, 2200);
    expect(goals.protein, 180);
    expect(goals.carbs, 220);
    expect(goals.fat, 70);
  });

  
  test('toMap saves nutrition goals correctly', () {
    NutritionGoals goals = NutritionGoals(
      calories: 2200,
      protein: 180,
      carbs: 220,
      fat: 70,
    );

    Map<String, dynamic> result = goals.toMap();

    expect(result['calories'], 2200);
    expect(result['protein'], 180);
    expect(result['carbs'], 220);
    expect(result['fat'], 70);
  });


  test('fromMap loads nutrition goals correctly', () {
    Map<String, dynamic> data = {
      'calories': 2200,
      'protein': 180.5,
      'carbs': 220,
      'fat': 70,
    };

    NutritionGoals goals = NutritionGoals.fromMap(data);

    expect(goals.calories, 2200);
    expect(goals.protein, 180.5);
    expect(goals.carbs, 220);
    expect(goals.fat, 70);
  });


  test('nutrition goals rejects invalid values', () {
    expect(
      () => NutritionGoals(calories: -500),
      throwsArgumentError,
    );

    expect(
      () => NutritionGoals(protein: 100001),
      throwsArgumentError,
    );

    expect(
      () => NutritionGoals(carbs: -10),
      throwsArgumentError,
    );

    expect(
      () => NutritionGoals(fat: 100001),
      throwsArgumentError,
    );
  });

  test('nutrition goals accepts minimum and maximum values', () {
    NutritionGoals minimum = NutritionGoals(
      calories: 0,
      protein: 0,
      carbs: 0,
      fat: 0,
    );

    NutritionGoals maximum = NutritionGoals(
      calories: 100000,
      protein: 100000,
      carbs: 100000,
      fat: 100000,
    );

    expect(minimum.calories, 0);
    expect(minimum.protein, 0);
    expect(minimum.carbs, 0);
    expect(minimum.fat, 0);

    expect(maximum.calories, 100000);
    expect(maximum.protein, 100000);
    expect(maximum.carbs, 100000);
    expect(maximum.fat, 100000);
  });

  
  test('fromMap handles missing nutrition values', () {
    Map<String, dynamic> data = {
      'calories': 2000,
      'protein': 150,
    };

    NutritionGoals goals = NutritionGoals.fromMap(data);

    expect(goals.calories, 2000);
    expect(goals.protein, 150);
    expect(goals.carbs, 0);
    expect(goals.fat, 0);
  });


}
