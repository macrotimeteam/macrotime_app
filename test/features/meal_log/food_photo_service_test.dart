import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('label text reaches the model separately from visual hints', () async {
    const channel = MethodChannel('macrotime/food_vision');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var resultName = 'Iced matcha';
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'estimate');
      final args = call.arguments as Map;
      expect(args['labelItem'], contains('Matcha'));
      expect(args['printedText'], isNot(contains('Order Name')));
      expect(args['customizations'], 'Almond Milk, No Whipped Cream');
      expect(args['visualHints'], isEmpty);
      return {
        'name': resultName,
        'portion': '1 cup',
        'calories': 120,
        'protein': 2,
        'carbs': 18,
        'fat': 4,
      };
    });

    const evidence = PhotoEvidence([
      'Order Name: ORDER#39',
      'Lobby (ToGo)',
      '2:25 PM',
      'T-Hatcha Cr/Del',
      'Almond Milk',
      'No Whipped Cream',
    ], [
      'structure',
      'water bottle'
    ]);

    final estimate = await FoodPhotoService().estimate(evidence, '');
    expect(estimate?.food.name,
        'Iced matcha \u00b7 Almond Milk \u00b7 No Whipped Cream');
    resultName = 'Structured water';
    expect(await FoodPhotoService().estimate(evidence, ''), isNull);
    resultName = 'Iced matcha with oat milk';
    expect(await FoodPhotoService().estimate(evidence, ''), isNull);
  });

  test('the captured photo reaches the model for portion estimation', () async {
    const channel = MethodChannel('macrotime/food_vision');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final photo = Uint8List.fromList([1, 2, 3]);
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'inspect':
          expect(call.arguments['photo'], photo);
          expect(call.arguments['classify'], true);
          return {
            'lines': ['V-Iced American'],
          };
        case 'estimate':
          expect(call.arguments['photo'], photo);
          expect(call.arguments['spanCm'], isNull);
          expect(call.arguments['labelItem'], 'Venti Iced Americano');
          expect(call.arguments['context'],
              'Iced Americano Venti from Havana Savannah');
          return {
            'name': 'Iced Americano',
            'portion': '1 venti cup',
            'calories': 20,
            'protein': 1,
            'carbs': 3,
            'fat': 0,
          };
        default:
          throw MissingPluginException();
      }
    });
    final service = FoodPhotoService();
    final evidence =
        await service.inspect(XFile.fromData(photo), classify: true);
    final estimate = await service.estimate(
        evidence, 'Ived Americano Venti from Havana Savannah');
    expect(estimate?.food.name, 'Iced Americano');
    expect(estimate?.portion, '1 venti cup');
  });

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
