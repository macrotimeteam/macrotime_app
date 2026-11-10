import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/grocery/services/purchase_transfer_service.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/kitchen/services/deficit_calculator.dart';

import '../kitchen/kitchen_repository_test.dart' show MemoryKitchenStore;

/// Grocery store whose writes can fail on demand.
class FlakyGroceryRepository extends GroceryRepository {
  FlakyGroceryRepository(super.store);
  bool failRemove = false;

  @override
  Future<void> removeAll(Iterable<String> ids) {
    if (failRemove) return Future.error(StateError('Storage unavailable'));
    return super.removeAll(ids);
  }
}

void main() {
  late MemoryKitchenStore groceryStore;
  late GroceryRepository grocery;
  late KitchenRepository kitchen;

  setUp(() {
    groceryStore = MemoryKitchenStore();
    grocery = GroceryRepository(groceryStore);
    kitchen = KitchenRepository(MemoryKitchenStore());
  });
  tearDown(() async {
    await grocery.dispose();
    await kitchen.dispose();
  });

  test('manual list: add, category, check-off, progress and persistence',
      () async {
    final milk = await grocery.add(
        name: 'Milk',
        quantity: 2,
        unit: KitchenUnit.liters,
        category: GroceryCategory.dairyEggs);
    await grocery.add(
        name: 'Bananas',
        quantity: 6,
        unit: KitchenUnit.count,
        category: GroceryCategory.produce);
    await grocery.markPurchased(milk, 2, KitchenUnit.liters);

    final reopened = GroceryRepository(groceryStore);
    addTearDown(reopened.dispose);
    final list = await reopened.readSnapshot();
    expect(list.total, 2);
    expect(list.purchasedCount, 1);
    expect(list.progress, 0.5);
    expect(list.isComplete, isFalse);
    expect(list.inCategory(GroceryCategory.produce).single.name, 'Bananas');

    await reopened.unmarkPurchased(milk);
    expect((await reopened.readSnapshot()).purchasedCount, 0);
  });

  test('adding the same food twice merges instead of duplicating', () async {
    await grocery.add(name: 'Egg', quantity: 6, unit: KitchenUnit.count);
    await grocery.add(name: 'eggs', quantity: 6, unit: KitchenUnit.count);
    await grocery.add(name: 'Rice', quantity: 500, unit: KitchenUnit.grams);
    await grocery.add(name: 'Rice', quantity: 1, unit: KitchenUnit.kilograms);
    final items = (await grocery.readSnapshot()).items;
    expect(items, hasLength(2));
    expect(items.firstWhere((i) => i.name == 'Egg').quantity, 12);
    expect(items.firstWhere((i) => i.name == 'Rice').quantity, 1500);
  });

  test('a purchased row is not merged into', () async {
    final id =
        await grocery.add(name: 'Eggs', quantity: 6, unit: KitchenUnit.count);
    await grocery.markPurchased(id, 6, KitchenUnit.count);
    await grocery.add(name: 'Eggs', quantity: 6, unit: KitchenUnit.count);
    expect((await grocery.readSnapshot()).items, hasLength(2));
  });

  test('re-adding the same deficits is idempotent', () async {
    final deficits = const DeficitCalculator().calculate([
      IngredientRequirement(name: 'Eggs', amount: 8, unit: KitchenUnit.count),
      IngredientRequirement(
          name: 'Spinach', amount: 200, unit: KitchenUnit.grams),
    ], [
      KitchenItem(
          id: 'e',
          name: 'Eggs',
          quantity: 6,
          unit: KitchenUnit.count,
          area: StorageArea.fridge),
    ]);
    await grocery.addDeficits(deficits);
    await grocery.addDeficits(deficits);
    final items = (await grocery.readSnapshot()).items;
    expect(items, hasLength(2));
    final eggs = items.firstWhere((i) => i.name == 'Eggs');
    expect(eggs.quantity, 2);
    expect(eggs.source, GrocerySource.deficit);
    expect(eggs.note, contains('already in your Kitchen'));
  });

  test('purchase-to-Kitchen uses the actual purchased quantity and storage',
      () async {
    final chicken = await grocery.add(
        name: 'Chicken breast',
        quantity: 1,
        unit: KitchenUnit.pounds,
        category: GroceryCategory.meatSeafood);
    await grocery.add(
        name: 'Ice cream',
        quantity: 1,
        unit: KitchenUnit.count,
        category: GroceryCategory.frozen);
    // Bought a different size than planned.
    await grocery.markPurchased(chicken, 680, KitchenUnit.grams);

    final result =
        await PurchaseTransferService(kitchen: kitchen, grocery: grocery)
            .transferPurchased();
    expect(result.moved, 1);

    final stocked = (await kitchen.readSnapshot()).items.single;
    expect(stocked.name, 'Chicken breast');
    expect(stocked.quantity, 680);
    expect(stocked.unit, KitchenUnit.grams);
    expect(stocked.area, StorageArea.fridge);
    // Unpurchased items stay on the list.
    expect((await grocery.readSnapshot()).items.single.name, 'Ice cream');
  });

  test('a retried transfer after a failure never duplicates Kitchen items',
      () async {
    final flaky = FlakyGroceryRepository(MemoryKitchenStore());
    addTearDown(flaky.dispose);
    final id =
        await flaky.add(name: 'Eggs', quantity: 12, unit: KitchenUnit.count);
    await flaky.markPurchased(id, 12, KitchenUnit.count);
    final service = PurchaseTransferService(kitchen: kitchen, grocery: flaky);

    flaky.failRemove = true;
    await expectLater(service.transferPurchased(), throwsStateError);
    expect((await kitchen.readSnapshot()).items, hasLength(1));

    flaky.failRemove = false;
    final retry = await service.transferPurchased();
    expect(retry.moved, 0);
    expect(retry.alreadyInKitchen, 1);
    expect((await kitchen.readSnapshot()).items, hasLength(1));
    expect((await flaky.readSnapshot()).isEmpty, isTrue);
  });

  test('transfer with nothing purchased is a no-op', () async {
    await grocery.add(name: 'Eggs', quantity: 12, unit: KitchenUnit.count);
    final result =
        await PurchaseTransferService(kitchen: kitchen, grocery: grocery)
            .transferPurchased();
    expect(result.total, 0);
    expect((await kitchen.readSnapshot()).items, isEmpty);
  });

  test('invalid amounts are rejected and corrupt data is never replaced',
      () async {
    expect(
        () => GroceryItem(
            id: 'a', name: 'Eggs', quantity: 1.5, unit: KitchenUnit.count),
        throwsArgumentError);
    final id =
        await grocery.add(name: 'Eggs', quantity: 6, unit: KitchenUnit.count);
    await expectLater(
        grocery.markPurchased(id, 0, KitchenUnit.count), throwsArgumentError);
    expect((await grocery.readSnapshot()).purchasedCount, 0);

    groceryStore.value = 'not JSON';
    await expectLater(grocery.readSnapshot(), throwsFormatException);
    await expectLater(
        grocery.add(name: 'Milk', quantity: 1, unit: KitchenUnit.liters),
        throwsFormatException);
    expect(groceryStore.value, 'not JSON');
  });
}
