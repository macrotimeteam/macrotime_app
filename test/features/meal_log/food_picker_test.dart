import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/meal_log/presentation/food_picker.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';
import 'package:macro_time/features/profile/data/in_memory_food_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

import '../../support/load_app_fonts.dart';

Map<String, dynamic> product(String code, String name) => {
      'code': code,
      'product_name': name,
      'nutriments': {
        'energy-kcal_100g': 150,
        'proteins_100g': 25,
        'fat_100g': 5,
        'carbohydrates_100g': 0,
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  setUpAll(() async {
    await FoodDataCentral.load();
    await FoodDataCentral.loadSearchFoods();
  });

  late InMemoryFoodRepository repository;
  late FoodLogSelection? reviewed;

  setUp(() async {
    repository = InMemoryFoodRepository();
    reviewed = null;
    await repository.saveFood(FoodRecord(
      id: 'chicken',
      name: 'Chicken Breast',
      type: 'generic',
      servingSize: 100,
      servingUnit: 'g',
      calories: 165,
    ));
  });

  Future<void> showPicker(
    WidgetTester tester,
    Future<List<Map<String, dynamic>>> Function(String) search,
  ) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: FoodPicker(
        repository: repository,
        onLog: (selection) async {
          reviewed = selection;
          return false;
        },
        searchPublicFoods: search,
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'a complete barcode lookup saves one serving without opening review',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final saved = <FoodLogSelection>[];
    final lookups = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Builder(builder: (context) {
        return Scaffold(
            body: Center(
                child: TextButton(
          child: const Text('Open picker'),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => FoodPicker(
              repository: repository,
              onLog: (_) async => throw StateError('Unexpected review screen'),
              onSaveDirect: (selection) async => saved.add(selection),
              findBarcode: (code) async {
                lookups.add(code);
                return {
                  ...product(code, 'Chicken Strips'),
                  'serving_quantity': 50,
                  'serving_quantity_unit': 'g',
                };
              },
            ),
          )),
        )));
      }),
    ));
    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Enter barcode'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '01234567');
    await tester.pump();
    await tester.tap(find.text('Look up'));
    await tester.pumpAndSettle();

    expect(lookups, ['01234567']);
    expect(saved.single.food.name, 'Chicken Strips');
    expect(saved.single.portion, '50.0 g');
    expect(saved.single.nutrition?.calories, 75);
    expect(find.text('Open picker'), findsOneWidget);
    expect(find.text('Logged Chicken Strips'), findsOneWidget);
    // Flutter checks debug overrides before tear-downs run, so reset here.
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('submitted search shows local and public chicken matches',
      (tester) async {
    final searches = <String>[];
    await showPicker(tester, (query) async {
      searches.add(query);
      return [
        product('123', 'Roasted Chicken'),
        product('456', 'Chicken Thighs'),
        product('123', 'Duplicate Chicken Pie'),
        {'code': '789', 'product_name': 'Missing nutrition'},
      ];
    });
    final field = find.byType(TextField);
    await tester.enterText(field, 'chicken');
    await tester.pumpAndSettle();

    expect(searches, isEmpty);
    expect(find.text('Chicken Breast'), findsOneWidget);

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(searches, ['chicken']);
    expect(find.text('Chicken Breast'), findsOneWidget);
    expect(find.text('Roasted Chicken'), findsOneWidget);
    expect(find.text('Saved foods'), findsNothing);
    expect(find.text('Open Food Facts'), findsNothing);
    expect(find.text('Duplicate Chicken Pie'), findsNothing);
    expect(find.text('Missing nutrition'), findsNothing);

    await tester.tap(find.text('Roasted Chicken'));
    await tester.pumpAndSettle();
    expect(reviewed?.food.source, 'open_food_facts');
    expect(reviewed?.food.calories, 150);
    expect(reviewed?.reviewNote, contains('Open Food Facts'));
    final results = find.descendant(
        of: find.byType(ListView), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(find.text('Chicken Thighs'), 200,
        scrollable: results);
    expect(find.text('Chicken Thighs'), findsOneWidget);
  });

  testWidgets('partial words rank the USDA match on each keystroke',
      (tester) async {
    final searches = <String>[];
    await showPicker(tester, (query) async {
      searches.add(query);
      return [product('123', 'Organic Chicken Br')];
    });
    final field = find.byType(TextField);
    String firstFood() =>
        (tester.widget<ListTile>(find.byType(ListTile).first).title as Text)
            .data!;
    for (final query in ['chick', 'chicken ', 'chicken b', 'chicken br']) {
      await tester.enterText(field, query);
      await tester.pump();
      expect(firstFood(), 'Chicken Breast');
    }
    expect(searches, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(searches, ['chicken br']);
    expect(firstFood(), 'Chicken Breast');
    await tester.enterText(field, 'edama');
    await tester.pump();
    expect(firstFood().toLowerCase(), contains('edamame'));
  });

  testWidgets('an idle query looks up more foods without closing the keyboard',
      (tester) async {
    final searches = <String>[];
    await showPicker(tester, (query) async {
      searches.add(query);
      return [product('123', 'Roasted Chicken')];
    });
    final field = find.byType(TextField);
    await tester.enterText(field, 'chi');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(field, 'chicken');
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pumpAndSettle();

    expect(searches, ['chicken']);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(find.text('Chicken Breast'), findsOneWidget);
    expect(find.text('Roasted Chicken'), findsOneWidget);
  });

  testWidgets('changing a query ignores a stale public search', (tester) async {
    final pending = Completer<List<Map<String, dynamic>>>();
    await showPicker(tester, (_) => pending.future);
    final field = find.byType(TextField);
    await tester.enterText(field, 'chicken');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find'));
    await tester.pump();
    await tester.enterText(field, 'rice');
    pending.complete([product('123', 'Roasted Chicken')]);
    await tester.pumpAndSettle();
    expect(find.text('Roasted Chicken'), findsNothing);
    expect(find.text('Chicken Breast'), findsNothing);
  });

  testWidgets('public search failure leaves USDA foods usable', (tester) async {
    await showPicker(tester, (_) async => throw StateError('offline'));
    await tester.enterText(find.byType(TextField), 'chicken breast');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find'));
    await tester.pumpAndSettle();
    expect(find.text('Could not look up more foods. Retry'), findsOneWidget);
    await tester.tap(find.text('Chicken Breast'));
    await tester.pumpAndSettle();
    expect(reviewed?.food.id, 'fdc_171477');
  });

  testWidgets('chicken breast ranks USDA first and excludes unrelated names',
      (tester) async {
    await showPicker(
        tester,
        (_) async => [
              product('1', 'Chicken'),
              product('2', 'Chicken Fillet'),
              product('3', 'Chicken Breast'),
              product('4', 'Breaded Chicken Breast with Rice'),
              product('5', 'Breaded Chicken Breast with Rice'),
              product('6', 'Chopped Chicken Breast'),
            ]);
    expect(find.text('Recommended'), findsOneWidget);
    expect(find.textContaining('USDA FoodData Central'), findsWidgets);
    await tester.enterText(find.byType(TextField), 'chicken breast');
    await tester.pump();
    await tester.tap(find.text('Find'));
    await tester.pumpAndSettle();
    final cards = tester.widgetList<ListTile>(find.byType(ListTile));
    final titles = cards.map((tile) => (tile.title as Text).data).toList();
    expect(titles.first, 'Chicken Breast');
    expect(titles.take(5), everyElement(contains('Chicken Breast')));
    expect(titles[5], 'Breaded Chicken Breast with Rice');
    expect(titles, hasLength(6));
    await tester.tap(find.text('Chicken Breast'));
    await tester.pumpAndSettle();
    expect(reviewed?.food.id, 'fdc_171477');
  });

  testWidgets('Quick Add computes energy and Library shows saved foods',
      (tester) async {
    await showPicker(tester, (_) async => []);
    await tester.tap(find.text('Quick Add'));
    await tester.pumpAndSettle();
    expect(find.text('Review entry'), findsOneWidget);
    await tester.enterText(find.bySemanticsLabel('Protein'), '20');
    await tester.enterText(find.bySemanticsLabel('Fat'), '5');
    await tester.pumpAndSettle();
    expect(find.text('Energy from entered macros: 125 kcal'), findsOneWidget);
    await tester.tap(find.text('Review entry'));
    await tester.pumpAndSettle();
    expect(reviewed?.food.calories, 125);
    expect(reviewed?.food.carbs, 0);

    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(find.text('Chicken Breast'), findsOneWidget);
    expect(find.text('Open Food Facts'), findsNothing);
  });
}
