import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/presentation/kitchen_screen.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

import 'kitchen_repository_test.dart' show MemoryKitchenStore;

void main() {
  late KitchenRepository kitchen;
  late GroceryRepository grocery;
  setUp(() {
    kitchen = KitchenRepository(MemoryKitchenStore());
    grocery = GroceryRepository(MemoryKitchenStore());
  });
  tearDown(() async {
    await kitchen.dispose();
    await grocery.dispose();
  });

  final yogurt = FoodRecord(
    id: 'off_123',
    name: 'Chobani Greek Yogurt',
    type: 'packaged',
    brand: 'Chobani',
    servingSize: 170,
    servingUnit: 'g',
  );

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 1600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: KitchenScreen(
          repository: kitchen,
          groceryRepository: grocery,
          foodSearch: (query) async =>
              query.toLowerCase().contains('yog') ? [yogurt] : const [],
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('a new food can be matched to a Food Database product',
      (tester) async {
    await open(tester);
    await tester.tap(find.text('Add food'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Match to food database'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Search food database'), 'yogurt');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chobani Greek Yogurt'));
    await tester.pumpAndSettle();
    expect(find.text('Chobani · Packaged product'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantity'), '4');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final item = (await kitchen.readSnapshot()).items.single;
    expect(item.name, 'Chobani Greek Yogurt');
    expect(item.foodRecordId, 'off_123');
    expect(item.brand, 'Chobani');
    expect(item.foodType, 'packaged');
    expect(find.text('Chobani'), findsOneWidget, reason: 'linked badge');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a match can be removed while editing', (tester) async {
    await kitchen.add(
        name: 'Greek yogurt',
        quantity: 2,
        unit: KitchenUnit.count,
        area: StorageArea.fridge,
        foodRecordId: 'off_123',
        brand: 'Chobani',
        foodType: 'packaged');
    await open(tester);
    await tester.tap(find.byTooltip('Actions for Greek yogurt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit / move'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove food match'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final item = (await kitchen.readSnapshot()).items.single;
    expect(item.foodRecordId, isNull);
    expect(item.brand, isNull);
  });

  testWidgets('summary card filters to low stock and search can be cleared',
      (tester) async {
    await kitchen.add(
        name: 'Milk',
        quantity: 50,
        unit: KitchenUnit.milliliters,
        area: StorageArea.fridge);
    await kitchen.add(
        name: 'Rice',
        quantity: 1,
        unit: KitchenUnit.kilograms,
        area: StorageArea.pantry);
    await open(tester);
    expect(find.text('ON HAND'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    await tester.tap(find.text('1 low on stock · tap to review'));
    await tester.pumpAndSettle();
    expect(find.text('Rice'), findsNothing);
    expect(find.text('Milk'), findsOneWidget);
    await tester.tap(find.text('Showing 1 low on stock · tap to show all'));
    await tester.pumpAndSettle();
    expect(find.text('Rice'), findsOneWidget);

    await tester.enterText(
        find.widgetWithText(TextField, 'Search inventory'), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('No matching foods'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Rice'), findsOneWidget);
    expect(find.text('Milk'), findsOneWidget);
  });

  testWidgets('Grocery Mode suggests low Kitchen foods to restock',
      (tester) async {
    await kitchen.add(
        name: 'Milk',
        quantity: 50,
        unit: KitchenUnit.milliliters,
        area: StorageArea.fridge);
    await open(tester);
    await tester.tap(find.text('Grocery'));
    await tester.pumpAndSettle();
    expect(find.text('Low in your Kitchen'), findsOneWidget);

    await tester.tap(find.byTooltip('Add Milk to list'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Quantity'), '1000');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final row = (await grocery.readSnapshot()).items.single;
    expect(row.name, 'Milk');
    expect(row.source, GrocerySource.lowStock);
    expect(find.text('Restock'), findsOneWidget);
    expect(find.text('Low in your Kitchen'), findsNothing,
        reason: 'already on the list');
    expect(tester.takeException(), isNull);
  });

  testWidgets('putting away food you already have adds to that row',
      (tester) async {
    await kitchen.add(
        name: 'Eggs',
        quantity: 2,
        unit: KitchenUnit.count,
        area: StorageArea.fridge);
    final id = await grocery.add(
        name: 'Eggs',
        quantity: 12,
        unit: KitchenUnit.count,
        category: GroceryCategory.dairyEggs);
    await grocery.markPurchased(id, 12, KitchenUnit.count);
    await open(tester);
    await tester.tap(find.text('Grocery'));
    await tester.pumpAndSettle();
    expect(find.text('Cart complete! Put it all away.'), findsOneWidget);
    expect(find.text('1/1'), findsOneWidget);

    await tester.tap(find.text('Put away 1'));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Put away 1 item in your Kitchen. Added to food you already had.'),
        findsOneWidget);
    final eggs = (await kitchen.readSnapshot()).items.single;
    expect(eggs.quantity, 14);
  });
}
