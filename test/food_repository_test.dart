import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/profile/data/in_memory_food_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

void main() {
  test('food can be saved and loaded by ID', () async {
    InMemoryFoodRepository repository = InMemoryFoodRepository();

    FoodRecord food = FoodRecord(
      id: 'food1',
      name: 'Chicken Breast',
      type: 'generic',
      servingSize: 100,
      servingUnit: 'g',
      calories: 165,
      protein: 31,
    );

    await repository.saveFood(food);

    FoodRecord? result = await repository.getFoodById('food1');

    expect(result?.name, 'Chicken Breast');
    expect(result?.calories, 165);
    expect(result?.protein, 31);
  });

  test('food can be searched by name', () async {
    InMemoryFoodRepository repository = InMemoryFoodRepository();

    await repository.saveFood(
      FoodRecord(
        id: 'food2',
        name: 'Chicken Thigh',
        type: 'generic',
        servingSize: 100,
        servingUnit: 'g',
      ),
    );

    await repository.saveFood(
      FoodRecord(
        id: 'food3',
        name: 'Salmon',
        type: 'generic',
        servingSize: 100,
        servingUnit: 'g',
      ),
    );

    List<FoodRecord> results = await repository.searchFoods('chicken');

    expect(results.length, 1);
    expect(results.first.name, 'Chicken Thigh');
  });

  test('food can be searched by brand', () async {
    InMemoryFoodRepository repository = InMemoryFoodRepository();

    await repository.saveFood(
      FoodRecord(
        id: 'food4',
        name: 'Protein Bar',
        type: 'packaged',
        brand: 'Test Brand',
        servingSize: 60,
        servingUnit: 'g',
      ),
    );

    List<FoodRecord> results = await repository.searchFoods('test brand');

    expect(results.length, 1);
    expect(results.first.name, 'Protein Bar');
  });

  test('food can be found by barcode', () async {
    InMemoryFoodRepository repository = InMemoryFoodRepository();

    await repository.saveFood(
      FoodRecord(
        id: 'food5',
        name: 'Protein Shake',
        type: 'packaged',
        barcode: '1234567890123',
        servingSize: 330,
        servingUnit: 'ml',
      ),
    );

    FoodRecord? result = await repository.getFoodByBarcode('1234567890123');

    expect(result?.name, 'Protein Shake');
  });

  test('saving the same ID updates the food', () async {
    InMemoryFoodRepository repository = InMemoryFoodRepository();

    await repository.saveFood(
      FoodRecord(
        id: 'food6',
        name: 'Rice',
        type: 'generic',
        servingSize: 100,
        servingUnit: 'g',
        calories: 130,
      ),
    );

    await repository.saveFood(
      FoodRecord(
        id: 'food6',
        name: 'Cooked Rice',
        type: 'generic',
        servingSize: 100,
        servingUnit: 'g',
        calories: 135,
      ),
    );

    FoodRecord? result = await repository.getFoodById('food6');

    expect(result?.name, 'Cooked Rice');
    expect(result?.calories, 135);
    expect(repository.foods.length, 1);
  });

  test('duplicate barcodes are rejected', () async {
    InMemoryFoodRepository repository = InMemoryFoodRepository();

    await repository.saveFood(
      FoodRecord(
        id: 'food7',
        name: 'Protein Bar',
        type: 'packaged',
        barcode: '9876543210123',
        servingSize: 60,
        servingUnit: 'g',
      ),
    );

    FoodRecord duplicate = FoodRecord(
      id: 'food8',
      name: 'Different Protein Bar',
      type: 'packaged',
      barcode: '9876543210123',
      servingSize: 50,
      servingUnit: 'g',
    );

    await expectLater(
      repository.saveFood(duplicate),
      throwsArgumentError,
    );

    expect(repository.foods.length, 1);
  });

  test('unknown foods return null', () async {
    InMemoryFoodRepository repository = InMemoryFoodRepository();

    FoodRecord? food = await repository.getFoodById('unknown');
    FoodRecord? barcode = await repository.getFoodByBarcode('000000');

    expect(food, null);
    expect(barcode, null);
  });
}
