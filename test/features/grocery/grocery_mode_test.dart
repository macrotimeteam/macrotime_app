import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/grocery/presentation/grocery_mode_view.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/presentation/kitchen_screen.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

import '../kitchen/kitchen_repository_test.dart' show MemoryKitchenStore;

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

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
            body: KitchenScreen(
                repository: kitchen, groceryRepository: grocery))));
    await tester.pumpAndSettle();
  }

  Future<void> openGrocery(WidgetTester tester) async {
    await open(tester);
    await tester.tap(find.text('Grocery'));
    await tester.pumpAndSettle();
  }

  testWidgets('grocery list can be built, completed and put away',
      (tester) async {
    await openGrocery(tester);
    expect(find.text('Your list is clear'), findsOneWidget);

    await tester.tap(find.text('Add to list'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Item name'), 'Eggs');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Quantity'), '12');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Eggs'), findsOneWidget);
    expect(find.text('0 of 1 in cart'), findsOneWidget);

    // One tap puts it in the cart with the planned amount.
    await tester.tap(find.text('Eggs'));
    await tester.pumpAndSettle();
    expect(find.text('Cart complete! Put it all away.'), findsOneWidget);
    expect(find.text('In cart · 12 count'), findsOneWidget);

    await tester.tap(find.text('Put away 1'));
    await tester.pumpAndSettle();
    expect(find.text('Put away 1 item in your Kitchen.'), findsOneWidget);
    expect((await grocery.readSnapshot()).isEmpty, isTrue);
    final stocked = (await kitchen.readSnapshot()).items.single;
    expect(stocked.quantityLabel, '12 count');
    expect(tester.takeException(), isNull);
  });

  testWidgets('actual bought amount can differ from the plan', (tester) async {
    await grocery.add(name: 'Rice', quantity: 1, unit: KitchenUnit.kilograms);
    await openGrocery(tester);
    await tester.tap(find.byTooltip('Grocery actions for Rice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Amount bought'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantity'), '2');
    await tester.tap(find.text('In cart'));
    await tester.pumpAndSettle();
    expect(find.text('In cart · bought 2 kg (planned 1 kg)'), findsOneWidget);
  });

  testWidgets('barcode scan checks off a purchase or records total on hand',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await grocery.add(name: 'Milk', quantity: 2, unit: KitchenUnit.liters);
    await grocery.add(
        name: 'Rice',
        quantity: 400,
        unit: KitchenUnit.grams,
        foodRecordId: 'off_012345678905');
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: SingleChildScrollView(
          child: GroceryModeView(
            grocery: grocery,
            kitchen: kitchen,
            findBarcode: (code) async => code == '012345678905'
                ? null
                : FoodRecord(
                    id: 'off_$code',
                    name: 'Milk',
                    type: 'packaged',
                    servingSize: 100,
                    servingUnit: 'mL',
                  ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> scan(String code) async {
      await tap(find.text('Scan barcode'));
      await tap(find.byTooltip('Enter barcode'));
      await tester.enterText(
          find.widgetWithText(TextField, 'Barcode digits'), code);
      await tester.pumpAndSettle();
      await tap(find.text('Look up'));
      expect(find.text('Check off a grocery item'), findsOneWidget);
    }

    for (final entered in ['0.5', '0.5', '2']) {
      await scan('00123456789012');
      await tap(find.text('Already have it'));
      final quantity = find.widgetWithText(TextFormField, 'Quantity');
      await tester.ensureVisible(quantity);
      await tester.enterText(quantity, entered);
      await tap(find.text('Save to Kitchen'));
      final stock = (await kitchen.readSnapshot()).items.single;
      expect(stock.quantity, double.parse(entered));
      final rows = (await grocery.readSnapshot()).items;
      if (entered == '2') {
        expect(rows.single.name, 'Rice');
      } else {
        expect(rows.singleWhere((row) => row.name == 'Milk').quantity, 1.5);
      }
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }

    await scan('012345678905');
    final quantity = find.widgetWithText(TextFormField, 'Quantity');
    await tester.enterText(quantity, '450');
    await tap(find.text('Check off'));
    final rice = (await grocery.readSnapshot()).items.single;
    expect(rice.purchasedLabel, '450 g');
    expect((await kitchen.readSnapshot()).items.single.name, 'Milk');
  });

  testWidgets('inventory "Use some" and "Add to grocery list" actions',
      (tester) async {
    await kitchen.add(
        name: 'Milk',
        quantity: 1,
        unit: KitchenUnit.liters,
        area: StorageArea.fridge);
    await open(tester);

    await tester.tap(find.byTooltip('Actions for Milk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use some'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantity'), '2');
    await tester.tap(find.text('Use'));
    await tester.pumpAndSettle();
    expect(find.text('You only have 1 L'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Quantity'), '0.95');
    await tester.tap(find.text('Use'));
    await tester.pumpAndSettle();
    expect(find.text('0.05 L · Fridge'), findsOneWidget);
    expect(find.text('Running low'), findsOneWidget);

    await tester.tap(find.byTooltip('Actions for Milk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to grocery list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final row = (await grocery.readSnapshot()).items.single;
    expect(row.name, 'Milk');
    expect(row.unit, KitchenUnit.liters);
    expect(tester.takeException(), isNull);
  });
}
