import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';

void main() {
  test('reads a label per serving and preserves printed portions', () {
    final imported = readNutritionLabel(
      name: 'Example cereal',
      barcode: '001234',
      lines: const [
        'Serving size 2/3 cup (40 g)',
        'Calories',
        '160',
        'Total Fat 2.5g',
        'Saturated Fat 0g',
        'Total Carbohydrate 30g',
        'Protein 4g',
      ],
    )!;
    expect(imported.servingLabel, '2/3 cup (40 g)');
    expect(imported.food.barcode, '001234');
    expect(imported.food.calories, 160);
    expect(imported.food.fat, 2.5);
    expect(imported.food.carbs, 30);
    expect(imported.food.protein, 4);
  });

  test('does not confuse unread nutrients with printed zeroes', () {
    final imported = readNutritionLabel(
      name: 'Example drink',
      lines: const ['Calories 90', 'Total Fat 0g', 'Protein <1g'],
    )!;
    expect(imported.servingLabel, isEmpty);
    expect(imported.food.fat, 0);
    expect(imported.food.carbs, isNull);
    expect(imported.food.protein, isNull);
    expect(imported.reviewNote, contains('Unread values are blank'));
    expect(readNutritionLabel(name: 'Example', lines: const ['Vitamin C 10mg']),
        isNull);
  });

  test('flags inconsistent calories and macros for review', () {
    expect(nutritionReviewNote('Label.', 100, 70, 20, 5),
        contains('differ substantially'));
    expect(nutritionReviewNote('Label.', 210, 15, 20, 8), 'Label.');
  });
}
