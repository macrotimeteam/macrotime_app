import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/kitchen/services/deficit_calculator.dart';
import 'package:macro_time/features/kitchen/services/kitchen_availability_service.dart';
import 'package:macro_time/features/kitchen/services/kitchen_summary_service.dart';

import 'kitchen_repository_test.dart' show MemoryKitchenStore;

KitchenItem item(String id, String name, double quantity, KitchenUnit unit) =>
    KitchenItem(
        id: id,
        name: name,
        quantity: quantity,
        unit: unit,
        area: StorageArea.fridge);

void main() {
  group('DeficitCalculator', () {
    const calculator = DeficitCalculator();

    test('required minus available, with no deficit when fully stocked', () {
      final result = calculator.calculate([
        IngredientRequirement(name: 'Eggs', amount: 4, unit: KitchenUnit.count),
        IngredientRequirement(
            name: 'Spinach', amount: 100, unit: KitchenUnit.grams),
      ], [
        item('e', 'Eggs', 6, KitchenUnit.count),
      ]);
      expect(result.single.name, 'Spinach');
      expect(result.single.status, MatchStatus.missing);
      expect(result.single.deficit, 100);
    });

    test('partial inventory leaves the remaining deficit', () {
      final result = calculator.calculate([
        IngredientRequirement(
            name: 'Chicken breast', amount: 1, unit: KitchenUnit.pounds),
      ], [
        item('c', 'Chicken breast', 200, KitchenUnit.grams),
      ]);
      expect(result.single.status, MatchStatus.partial);
      expect(result.single.deficit, closeTo(0.559, 0.001));
    });

    test('inventory used by one recipe is not counted again for another', () {
      final result = calculator.calculate([
        IngredientRequirement(name: 'Egg', amount: 4, unit: KitchenUnit.count),
        IngredientRequirement(name: 'eggs', amount: 4, unit: KitchenUnit.count),
      ], [
        item('e', 'Eggs', 6, KitchenUnit.count),
      ]);
      // Combined into one 8-egg requirement: 6 on hand → 2 to buy.
      expect(result.single.deficit, 2);
    });

    test('shared inventory is consumed across different requirements', () {
      final result = calculator.calculate([
        IngredientRequirement(
            name: 'Rice', amount: 300, unit: KitchenUnit.grams),
        IngredientRequirement(name: 'Rice', amount: 1, unit: KitchenUnit.count),
      ], [
        item('r', 'Rice', 400, KitchenUnit.grams),
      ]);
      // Mass requirement uses 300 g; the count requirement cannot use grams.
      expect(result.single.requirement.unit, KitchenUnit.count);
      expect(result.single.needsReview, isTrue);
      expect(result.single.deficit, 1);
    });

    test('uncertain matches never subtract inventory', () {
      final result = calculator.calculate([
        IngredientRequirement(
            name: 'Milk', amount: 500, unit: KitchenUnit.milliliters),
      ], [
        item('m', 'Oat milk', 2, KitchenUnit.liters),
      ]);
      expect(result.single.status, MatchStatus.unresolved);
      expect(result.single.deficit, 500);
      expect(result.single.available, isNull);
    });

    test('requirements without amounts are rejected', () {
      expect(
          () => calculator.calculate([IngredientRequirement(name: 'Salt')], []),
          throwsArgumentError);
    });
  });

  group('Partial use', () {
    late KitchenRepository repository;
    setUp(() => repository = KitchenRepository(MemoryKitchenStore()));
    tearDown(() => repository.dispose());

    Future<KitchenItem> only() async =>
        (await repository.readSnapshot()).items.single;

    test('uses part of an item in a compatible unit without changing its unit',
        () async {
      await repository.add(
          name: 'Rice',
          quantity: 1,
          unit: KitchenUnit.kilograms,
          area: StorageArea.pantry);
      await repository.consume((await only()).id, 250, KitchenUnit.grams);
      final rice = await only();
      expect(rice.quantity, 0.75);
      expect(rice.unit, KitchenUnit.kilograms);
    });

    test('using everything removes the item', () async {
      await repository.add(
          name: 'Eggs',
          quantity: 2,
          unit: KitchenUnit.count,
          area: StorageArea.fridge);
      await repository.consume((await only()).id, 2, KitchenUnit.count);
      expect((await repository.readSnapshot()).items, isEmpty);
    });

    test('over-use, wrong unit kind and fractional counts are rejected',
        () async {
      await repository.add(
          name: 'Eggs',
          quantity: 2,
          unit: KitchenUnit.count,
          area: StorageArea.fridge);
      final id = (await only()).id;
      await expectLater(
          repository.consume(id, 3, KitchenUnit.count), throwsArgumentError);
      await expectLater(
          repository.consume(id, 50, KitchenUnit.grams), throwsArgumentError);
      await expectLater(
          repository.consume(id, 0.5, KitchenUnit.count), throwsArgumentError);
      expect((await only()).quantity, 2);
    });

    test('addAllIfAbsent is duplicate-safe', () async {
      final eggs = item('grocery-1', 'Eggs', 12, KitchenUnit.count);
      expect(await repository.addAllIfAbsent([eggs]), 1);
      expect(await repository.addAllIfAbsent([eggs]), 0);
      expect((await repository.readSnapshot()).items, hasLength(1));
    });
  });

  group('Cross-feature contracts', () {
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

    test('AI availability provider answers without UI code', () async {
      await kitchen.add(
          name: 'Eggs',
          quantity: 1,
          unit: KitchenUnit.count,
          area: StorageArea.fridge);
      KitchenAvailabilityProvider provider =
          KitchenAvailabilityService(kitchen);
      final match = await provider.match(IngredientRequirement(
          name: 'egg', amount: 3, unit: KitchenUnit.count));
      expect(match.status, MatchStatus.partial);
      final deficits = await provider.deficits([
        IngredientRequirement(name: 'egg', amount: 3, unit: KitchenUnit.count)
      ]);
      expect(deficits.single.deficit, 2);
      final hints = await provider.planningHints();
      expect(hints.onHand.single, 'Eggs (1 count, Fridge)');
      expect(hints.runningLow, hints.onHand);
      expect(hints.toJson()['usage'], contains('do not limit'));
    });

    test('dashboard summary reflects kitchen and grocery changes', () async {
      final service = KitchenSummaryService(kitchen: kitchen, grocery: grocery);
      await kitchen.add(
          name: 'Milk',
          quantity: 50,
          unit: KitchenUnit.milliliters,
          area: StorageArea.fridge);
      await kitchen.add(
          name: 'Rice',
          quantity: 2,
          unit: KitchenUnit.kilograms,
          area: StorageArea.pantry);
      final id = await grocery.add(
          name: 'Bread', quantity: 1, unit: KitchenUnit.count);
      await grocery.add(name: 'Apples', quantity: 4, unit: KitchenUnit.count);
      await grocery.markPurchased(id, 1, KitchenUnit.count);
      final summary = await service.read();
      expect(summary.totalItems, 2);
      expect(summary.itemsByArea[StorageArea.fridge], 1);
      expect(summary.runningLow, ['Milk']);
      expect(summary.groceryRemaining, 1);
      expect(summary.groceryProgress, 0.5);

      final next = service.watch().skip(1).first;
      await grocery.markPurchased(
          (await grocery.readSnapshot())
              .items
              .firstWhere((i) => !i.isPurchased)
              .id,
          4,
          KitchenUnit.count);
      expect((await next).groceryProgress, 1);
    });
  });
}
