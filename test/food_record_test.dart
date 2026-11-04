import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

void main() {
  test('food record saves food information', () {
    FoodRecord food = FoodRecord(
      id: 'food1',
      name: 'Chicken Breast',
      type: 'generic',
      servingSize: 100,
      servingUnit: 'g',
      calories: 165,
      protein: 31,
      carbs: 0,
      fat: 3.6,
    );

    expect(food.id, 'food1');
    expect(food.name, 'Chicken Breast');
    expect(food.type, 'generic');
    expect(food.servingSize, 100);
    expect(food.servingUnit, 'g');
    expect(food.servingsPerContainer, 1);
    expect(food.calories, 165);
    expect(food.protein, 31);
    expect(food.carbs, 0);
    expect(food.fat, 3.6);
  });

  test('food can have missing nutrition information', () {
    FoodRecord food = FoodRecord(
      id: 'food2',
      name: 'Restaurant Burger',
      type: 'restaurant',
      servingSize: 1,
      servingUnit: 'burger',
    );

    expect(food.calories, null);
    expect(food.protein, null);
    expect(food.carbs, null);
    expect(food.fat, null);
  });

  test('food accepts the three food types', () {
    List<String> types = ['packaged', 'restaurant', 'generic'];

    for (String type in types) {
      FoodRecord food = FoodRecord(
        id: 'food3',
        name: 'Test Food',
        type: type,
        servingSize: 1,
        servingUnit: 'serving',
      );

      expect(food.type, type);
    }
  });

  test('food rejects an invalid type', () {
    expect(
      () => FoodRecord(
        id: 'food4',
        name: 'Test Food',
        type: 'homemade',
        servingSize: 100,
        servingUnit: 'g',
      ),
      throwsArgumentError,
    );
  });

  test('food needs an ID and name', () {
    expect(
      () => FoodRecord(
        id: '',
        name: 'Chicken',
        type: 'generic',
        servingSize: 100,
        servingUnit: 'g',
      ),
      throwsArgumentError,
    );

    expect(
      () => FoodRecord(
        id: 'food5',
        name: '',
        type: 'generic',
        servingSize: 100,
        servingUnit: 'g',
      ),
      throwsArgumentError,
    );
  });

  test('food rejects invalid servings', () {
    expect(
      () => FoodRecord(
        id: 'food6',
        name: 'Chicken',
        type: 'generic',
        servingSize: -10,
        servingUnit: 'g',
      ),
      throwsArgumentError,
    );

    expect(
      () => FoodRecord(
        id: 'food7',
        name: 'Protein Bar',
        type: 'packaged',
        servingSize: 60,
        servingUnit: 'g',
        servingsPerContainer: 0,
      ),
      throwsArgumentError,
    );
  });

  test('food rejects negative nutrition values', () {
    expect(
      () => FoodRecord(
        id: 'food8',
        name: 'Chicken',
        type: 'generic',
        servingSize: 100,
        servingUnit: 'g',
        calories: -100,
      ),
      throwsArgumentError,
    );

    expect(
      () => FoodRecord(
        id: 'food9',
        name: 'Chicken',
        type: 'generic',
        servingSize: 100,
        servingUnit: 'g',
        protein: -5,
      ),
      throwsArgumentError,
    );
  });

  test('toMap saves food values', () {
    FoodRecord food = FoodRecord(
      id: 'food10',
      name: 'Protein Bar',
      type: 'packaged',
      servingSize: 60,
      servingUnit: 'g',
      servingsPerContainer: 2,
      calories: 200,
      protein: 20,
    );

    Map<String, dynamic> data = food.toMap();

    expect(data['id'], 'food10');
    expect(data['name'], 'Protein Bar');
    expect(data['type'], 'packaged');
    expect(data['servingSize'], 60);
    expect(data['servingUnit'], 'g');
    expect(data['servingsPerContainer'], 2);
    expect(data['calories'], 200);
    expect(data['protein'], 20);
    expect(data['carbs'], null);
    expect(data['fat'], null);
  });

  test('fromMap loads food values', () {
    Map<String, dynamic> data = {
      'id': 'food11',
      'name': 'Salmon',
      'type': 'generic',
      'servingSize': 100,
      'servingUnit': 'g',
      'calories': 208,
      'protein': 20.4,
      'carbs': 0,
      'fat': 13.4,
    };

    FoodRecord food = FoodRecord.fromMap(data);

    expect(food.id, 'food11');
    expect(food.name, 'Salmon');
    expect(food.calories, 208);
    expect(food.protein, 20.4);
    expect(food.carbs, 0);
    expect(food.fat, 13.4);
    expect(food.servingsPerContainer, 1);
  });

  test('fromMap keeps missing nutrition as null', () {
    Map<String, dynamic> data = {
      'id': 'food12',
      'name': 'Restaurant Meal',
      'type': 'restaurant',
      'servingSize': 1,
      'servingUnit': 'meal',
    };

    FoodRecord food = FoodRecord.fromMap(data);

    expect(food.calories, null);
    expect(food.protein, null);
    expect(food.carbs, null);
    expect(food.fat, null);
  });
}
