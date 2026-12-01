import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/profile/data/in_memory_food_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/profile/presentation/food_search_screen.dart';

import 'support/load_app_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);

  Future<InMemoryFoodRepository> savedFoods() async {
    final repository = InMemoryFoodRepository();
    for (final name in ['Chicken Breast', 'Salmon', 'White Rice']) {
      await repository.saveFood(FoodRecord(
          id: name,
          name: name,
          type: 'generic',
          servingSize: 100,
          servingUnit: 'g'));
    }
    return repository;
  }

  testWidgets('an empty library does not seed sample foods', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const FoodSearchScreen(),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Food Search'), findsOneWidget);
    expect(find.text('Chicken Breast'), findsNothing);
    expect(find.text('Salmon'), findsNothing);
    expect(find.text('White Rice'), findsNothing);
    expect(find.text('No foods found'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('searching shows matching foods', (tester) async {
    final repository = await savedFoods();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: FoodSearchScreen(repository: repository),
      ),
    );

    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'chicken',
    );

    await tester.pumpAndSettle();

    expect(find.text('Chicken Breast'), findsOneWidget);
    expect(find.text('Salmon'), findsNothing);
    expect(find.text('White Rice'), findsNothing);
  });

  testWidgets('searching unknown food shows message', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const FoodSearchScreen(),
      ),
    );

    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'pizza',
    );

    await tester.pumpAndSettle();

    expect(find.text('No foods found'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('clearing search shows all foods again', (tester) async {
    final repository = await savedFoods();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: FoodSearchScreen(repository: repository),
      ),
    );

    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'rice');
    await tester.pumpAndSettle();

    expect(find.text('White Rice'), findsOneWidget);
    expect(find.text('Chicken Breast'), findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    expect(find.text('Chicken Breast'), findsOneWidget);
    expect(find.text('Salmon'), findsOneWidget);
    expect(find.text('White Rice'), findsOneWidget);
  });
}
