import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/profile/data/open_food_facts_converter.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

void main() {
  OpenFoodFactsConverter converter = OpenFoodFactsConverter();

  test('converts a packaged product', () {
    Map<String, dynamic> product = {
      'code': '1234567890123',
      'product_name': 'Protein Bar',
      'brands': 'Test Brand',
      'serving_quantity': 50,
      'serving_quantity_unit': 'g',
      'nutriments': {
        'energy-kcal_100g': 400,
        'proteins_100g': 20,
        'carbohydrates_100g': 40,
        'fat_100g': 10,
      },
    };

    FoodRecord? food = converter.convertProduct(product);

    expect(food, isNotNull);
    expect(food!.name, 'Protein Bar');
    expect(food.brand, 'Test Brand');
    expect(food.barcode, '1234567890123');
    expect(food.type, 'packaged');

    expect(food.servingSize, 50);
    expect(food.servingUnit, 'g');

    expect(food.calories, 200);
    expect(food.protein, 10);
    expect(food.carbs, 20);
    expect(food.fat, 5);
  });

  test('uses 100 grams when serving size is missing', () {
    Map<String, dynamic> product = {
      'code': '9876543210987',
      'product_name': 'Rice',
      'nutriments': {
        'energy-kcal_100g': 130,
        'proteins_100g': 2.7,
      },
    };

    FoodRecord? food = converter.convertProduct(product);

    expect(food, isNotNull);
    expect(food!.servingSize, 100);
    expect(food.servingUnit, 'g');
    expect(food.calories, 130);
    expect(food.protein, 2.7);
  });

  test('does not invent missing nutrition values', () {
    Map<String, dynamic> product = {
      'code': '1111111111111',
      'product_name': 'Mystery Snack',
      'nutriments': {},
    };

    FoodRecord? food = converter.convertProduct(product);

    expect(food, isNotNull);
    expect(food!.calories, isNull);
    expect(food.protein, isNull);
    expect(food.carbs, isNull);
    expect(food.fat, isNull);
  });

  test('converts allergens and ingredients', () {
    Map<String, dynamic> product = {
      'code': '2222222222222',
      'product_name': 'Peanut Cookies',
      'ingredients_text': 'Flour, peanuts, sugar',
      'allergens_tags': ['en:peanuts', 'en:gluten'],
    };

    FoodRecord? food = converter.convertProduct(product);

    expect(food, isNotNull);
    expect(food!.ingredients, contains('Flour, peanuts, sugar'));
    expect(food.allergens, contains('peanuts'));
    expect(food.allergens, contains('gluten'));
  });

  test('rejects products missing a name or barcode', () {
    Map<String, dynamic> missingName = {
      'code': '3333333333333',
    };

    Map<String, dynamic> missingBarcode = {
      'product_name': 'Unknown Food',
    };

    expect(converter.convertProduct(missingName), isNull);
    expect(converter.convertProduct(missingBarcode), isNull);
  });

  test('marks imported foods as unverified', () {
    Map<String, dynamic> product = {
      'code': '4444444444444',
      'product_name': 'Greek Yogurt',
    };

    FoodRecord? food = converter.convertProduct(product);

    expect(food, isNotNull);
    expect(food!.source, 'open_food_facts');
    expect(food.verificationStatus, 'unverified');
  });
}
