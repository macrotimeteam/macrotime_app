import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/profile/data/in_memory_food_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/profile/presentation/food_form_screen.dart';

import 'support/load_app_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);

  testWidgets('add food form shows the main fields', (tester) async {
    InMemoryFoodRepository repository = InMemoryFoodRepository();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: FoodFormScreen(repository: repository),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Add Food'), findsOneWidget);
    expect(find.text('Food Name'), findsOneWidget);
    expect(find.text('Food Type'), findsOneWidget);
    expect(find.text('Serving Unit'), findsOneWidget);
    expect(find.text('Nutrition Information'), findsOneWidget);
  });

  testWidgets('food form saves a new food', (tester) async {
    InMemoryFoodRepository repository = InMemoryFoodRepository();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: FoodFormScreen(repository: repository),
      ),
    );

    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Food Name'),
      'Greek Yogurt',
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Calories'),
      '100',
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Protein (g)'),
      '15',
    );

    await tester.ensureVisible(find.text('Save Food'));
    await tester.pumpAndSettle();

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -250),
    );

    await tester.pumpAndSettle();

    await tester.tap(find.text('Save Food'));
    await tester.pumpAndSettle();

    List<FoodRecord> foods = await repository.searchFoods('Greek Yogurt');

    expect(foods.length, 1);
    expect(foods.first.name, 'Greek Yogurt');
    expect(foods.first.calories, 100);
    expect(foods.first.protein, 15);
    expect(tester.takeException(), isNull);
  });

  testWidgets('edit food form updates an existing food', (tester) async {
    InMemoryFoodRepository repository = InMemoryFoodRepository();

    FoodRecord food = FoodRecord(
      id: 'food1',
      name: 'Greek Yogurt',
      type: 'packaged',
      servingSize: 170,
      servingUnit: 'g',
      calories: 100,
    );

    await repository.saveFood(food);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: FoodFormScreen(
          repository: repository,
          food: food,
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Edit Food'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Calories'),
      '120',
    );

    await tester.ensureVisible(find.text('Save Food'));
    await tester.pumpAndSettle();

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -250),
    );

    await tester.pumpAndSettle();

    await tester.tap(find.text('Save Food'));
    await tester.pumpAndSettle();

    FoodRecord? result = await repository.getFoodById('food1');

    expect(result, isNotNull);
    expect(result!.name, 'Greek Yogurt');
    expect(result.calories, 120);
    expect(result.servingSize, 170);
    expect(repository.foods.length, 1);
    expect(tester.takeException(), isNull);
  });
}
