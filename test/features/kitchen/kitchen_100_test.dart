import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/grocery/services/purchase_transfer_service.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/kitchen/services/kitchen_availability_service.dart';
import 'package:macro_time/features/kitchen/services/kitchen_matcher.dart';
import 'package:macro_time/features/kitchen/services/kitchen_remote_mirror.dart';
import 'package:macro_time/features/kitchen/services/kitchen_summary_service.dart';

import 'kitchen_repository_test.dart' show MemoryKitchenStore;

KitchenItem stock(
  String name,
  double quantity,
  KitchenUnit unit, {
  String? id,
  String? foodRecordId,
  String? brand,
  String? foodType,
  String? preparationState,
  StorageArea area = StorageArea.fridge,
}) =>
    KitchenItem(
      id: id ?? name,
      name: name,
      quantity: quantity,
      unit: unit,
      area: area,
      foodRecordId: foodRecordId,
      brand: brand,
      foodType: foodType,
      preparationState: preparationState,
    );

class FakeMirror implements KitchenRemoteMirror {
  final calls = <List<KitchenItem>>[];
  bool online = true;

  @override
  Future<bool> replaceAll(List<KitchenItem> items) async {
    if (!online) return false;
    calls.add(items);
    return true;
  }
}

void main() {
  group('Matching against canonical and packaged foods', () {
    const matcher = KitchenMatcher();

    test('a generic need is met by a linked packaged product of that food', () {
      final result = matcher.match(
        IngredientRequirement(
            name: 'Greek yogurt', amount: 1, unit: KitchenUnit.count),
        [
          stock('Chobani Greek Yogurt', 2, KitchenUnit.count,
              foodRecordId: 'off_123',
              brand: 'Chobani',
              foodType: KitchenFoodType.packaged),
        ],
      );
      expect(result.confidence, MatchConfidence.high);
      expect(result.status, MatchStatus.available);
    });

    test('brand words in an unlinked name stay an uncertain candidate', () {
      final result = matcher.match(
        IngredientRequirement(name: 'Greek yogurt'),
        [stock('Chobani Greek Yogurt', 2, KitchenUnit.count)],
      );
      expect(result.confidence, MatchConfidence.low);
      expect(result.status, MatchStatus.unresolved);
      expect(result.matchedItems, isEmpty);
    });

    test('a requested brand is only confirmed by that brand', () {
      final requirement = IngredientRequirement(
          name: 'Milk', brand: 'Fairlife', amount: 1, unit: KitchenUnit.liters);
      final other = matcher.match(requirement, [
        stock('Milk', 2, KitchenUnit.liters, brand: 'Kirkland'),
      ]);
      expect(other.status, MatchStatus.unresolved);
      expect(other.candidates.single.brand, 'Kirkland');

      final same = matcher.match(requirement, [
        stock('Fairlife Milk', 2, KitchenUnit.liters, brand: 'fairlife'),
      ]);
      expect(same.confidence, MatchConfidence.high);
      expect(same.status, MatchStatus.available);
    });

    test('a cooked FoodRecord never satisfies a raw ingredient', () {
      final cooked = stock('Chicken breast', 300, KitchenUnit.grams,
          foodRecordId: 'fdc_cooked', preparationState: 'cooked');
      final raw = matcher.match(
        IngredientRequirement(
            name: 'Raw chicken breast', amount: 200, unit: KitchenUnit.grams),
        [cooked],
      );
      expect(raw.status, MatchStatus.missing);

      final unstated = matcher.match(
        IngredientRequirement(name: 'Chicken breast'),
        [cooked],
      );
      expect(unstated.status, MatchStatus.unresolved);
    });

    test('a recorded raw state matches an ingredient that does not say', () {
      final result = matcher.match(
        IngredientRequirement(
            name: 'Rice', amount: 100, unit: KitchenUnit.grams),
        [
          stock('Rice', 1, KitchenUnit.kilograms,
              foodRecordId: 'fdc_rice', preparationState: 'raw')
        ],
      );
      expect(result.confidence, MatchConfidence.high);
      expect(result.status, MatchStatus.available);
    });

    test('an AI-chosen kitchenItemId pins the match to that item', () {
      final items = [
        stock('Eggs', 2, KitchenUnit.count, id: 'a'),
        stock('Eggs', 12, KitchenUnit.count, id: 'b'),
      ];
      final pinned = matcher.match(
        IngredientRequirement(
            name: 'Egg',
            amount: 3,
            unit: KitchenUnit.count,
            kitchenItemId: 'a'),
        items,
      );
      expect(pinned.confidence, MatchConfidence.exact);
      expect(pinned.matchedItems.map((i) => i.id), ['a']);
      expect(pinned.status, MatchStatus.partial);

      final gone = matcher.match(
        IngredientRequirement(
            name: 'Egg',
            amount: 3,
            unit: KitchenUnit.count,
            kitchenItemId: 'x'),
        items,
      );
      expect(gone.status, MatchStatus.available);
      expect(gone.availableAmount, 14);
    });
  });

  group('Putting purchases away', () {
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

    test('a purchase of food already on hand adds to that row', () async {
      await kitchen.add(
          name: 'Eggs',
          quantity: 2,
          unit: KitchenUnit.count,
          area: StorageArea.fridge);
      final id = await grocery.add(
          name: 'eggs', quantity: 12, unit: KitchenUnit.count);
      await grocery.markPurchased(id, 12, KitchenUnit.count);
      // Category "Other" would suggest Other; put it in the fridge.
      final result =
          await PurchaseTransferService(kitchen: kitchen, grocery: grocery)
              .transferPurchased(areaFor: (_) => StorageArea.fridge);
      expect(result.moved, 1);
      expect(result.merged, 1);
      final eggs = (await kitchen.readSnapshot()).items.single;
      expect(eggs.quantity, 14);
      expect(eggs.name, 'Eggs');
    });

    test('merging converts within a dimension and keeps the row unit',
        () async {
      await kitchen.add(
          name: 'Rice',
          quantity: 1,
          unit: KitchenUnit.kilograms,
          area: StorageArea.pantry);
      final receipt = await kitchen.receivePurchases([
        stock('Rice', 500, KitchenUnit.grams,
            id: 'grocery-1', area: StorageArea.pantry),
      ]);
      expect(receipt.merged, 1);
      final rice = (await kitchen.readSnapshot()).items.single;
      expect(rice.quantity, 1.5);
      expect(rice.unit, KitchenUnit.kilograms);
    });

    test('different area, unit kind, brand or record become new rows',
        () async {
      await kitchen.add(
          name: 'Milk',
          quantity: 1,
          unit: KitchenUnit.liters,
          area: StorageArea.fridge);
      final receipt = await kitchen.receivePurchases([
        stock('Milk', 1, KitchenUnit.liters,
            id: 'grocery-a', area: StorageArea.pantry),
        stock('Milk', 2, KitchenUnit.count, id: 'grocery-b'),
        stock('Milk', 1, KitchenUnit.liters,
            id: 'grocery-c', brand: 'Fairlife'),
        stock('Milk', 1, KitchenUnit.liters,
            id: 'grocery-d', foodRecordId: 'fdc_milk'),
      ]);
      expect(receipt.added, 4);
      expect(receipt.merged, 0);
      expect((await kitchen.readSnapshot()).items, hasLength(5));
    });

    test('a received purchase is never applied twice, even after merging',
        () async {
      await kitchen.add(
          name: 'Eggs',
          quantity: 2,
          unit: KitchenUnit.count,
          area: StorageArea.fridge);
      final purchase = stock('Eggs', 12, KitchenUnit.count, id: 'grocery-7');
      expect((await kitchen.receivePurchases([purchase])).merged, 1);
      final retry = await kitchen.receivePurchases([purchase]);
      expect(retry.alreadyReceived, 1);
      expect((await kitchen.readSnapshot()).items.single.quantity, 14);
    });

    test('receipts survive reopening the Kitchen', () async {
      final store = MemoryKitchenStore();
      final first = KitchenRepository(store);
      await first.receivePurchases(
          [stock('Eggs', 6, KitchenUnit.count, id: 'grocery-9')]);
      await first.consume('grocery-9', 6, KitchenUnit.count);
      await first.dispose();
      final reopened = KitchenRepository(store);
      addTearDown(reopened.dispose);
      final retry = await reopened.receivePurchases(
          [stock('Eggs', 6, KitchenUnit.count, id: 'grocery-9')]);
      expect(retry.alreadyReceived, 1);
      expect((await reopened.readSnapshot()).items, isEmpty);
    });

    test('older saved Kitchens without receipts or links still load', () async {
      final store = MemoryKitchenStore()
        ..value = jsonEncode({
          'version': 1,
          'items': [
            {
              'id': 'a',
              'name': 'Rice',
              'quantity': 2,
              'unit': 'kilograms',
              'area': 'pantry',
              'foodRecordId': null,
            }
          ],
        });
      final repository = KitchenRepository(store);
      addTearDown(repository.dispose);
      final rice = (await repository.readSnapshot()).items.single;
      expect(rice.brand, isNull);
      expect(rice.isLinked, isFalse);
    });
  });

  group('Using ingredients for a meal', () {
    late KitchenRepository kitchen;
    late KitchenAvailabilityService service;
    setUp(() {
      kitchen = KitchenRepository(MemoryKitchenStore());
      service = KitchenAvailabilityService(kitchen);
    });
    tearDown(() => kitchen.dispose());

    test('uses what is on hand, reports the rest, never touches candidates',
        () async {
      await kitchen.add(
          name: 'Rice',
          quantity: 300,
          unit: KitchenUnit.grams,
          area: StorageArea.pantry);
      await kitchen.add(
          name: 'Chocolate milk',
          quantity: 1,
          unit: KitchenUnit.liters,
          area: StorageArea.fridge);
      await kitchen.add(
          name: 'Eggs',
          quantity: 6,
          unit: KitchenUnit.count,
          area: StorageArea.fridge);

      final result = await service.useIngredients('meal-1', [
        IngredientRequirement(
            name: 'Rice', amount: 0.5, unit: KitchenUnit.kilograms),
        IngredientRequirement(
            name: 'Milk', amount: 250, unit: KitchenUnit.milliliters),
        IngredientRequirement(name: 'Egg', amount: 2, unit: KitchenUnit.count),
      ]);

      expect(result.applied, isTrue);
      expect(result.used.map((use) => use.label),
          containsAll(['300 g Rice', '2 count Eggs']));
      final rice =
          result.notCovered.firstWhere((a) => a.requirement.name == 'Rice');
      expect(rice.shortfall, 0.2);
      final milk =
          result.notCovered.firstWhere((a) => a.requirement.name == 'Milk');
      expect(milk.needsReview, isTrue);

      final left = (await kitchen.readSnapshot()).items;
      expect(left.map((item) => item.name),
          unorderedEquals(['Chocolate milk', 'Eggs']));
      expect(left.firstWhere((item) => item.name == 'Eggs').quantity, 4);
      expect(
          left.firstWhere((item) => item.name == 'Chocolate milk').quantity, 1);
    });

    test('the same meal never removes food twice', () async {
      await kitchen.add(
          name: 'Eggs',
          quantity: 6,
          unit: KitchenUnit.count,
          area: StorageArea.fridge);
      final need = [
        IngredientRequirement(name: 'Eggs', amount: 2, unit: KitchenUnit.count)
      ];
      expect((await service.useIngredients('meal-2', need)).applied, isTrue);
      final retry = await service.useIngredients('meal-2', need);
      expect(retry.applied, isFalse);
      expect(retry.used, isEmpty);
      expect((await kitchen.readSnapshot()).items.single.quantity, 4);
    });

    test('a batch of uses is all-or-nothing', () async {
      await kitchen.add(
          name: 'Eggs',
          quantity: 2,
          unit: KitchenUnit.count,
          area: StorageArea.fridge);
      await kitchen.add(
          name: 'Rice',
          quantity: 100,
          unit: KitchenUnit.grams,
          area: StorageArea.pantry);
      final items = (await kitchen.readSnapshot()).items;
      final eggs = items.firstWhere((i) => i.name == 'Eggs');
      final rice = items.firstWhere((i) => i.name == 'Rice');
      await expectLater(
        kitchen.consumeAll('meal-3', [
          KitchenConsumption(
              itemId: eggs.id, amount: 1, unit: KitchenUnit.count),
          KitchenConsumption(
              itemId: rice.id, amount: 1, unit: KitchenUnit.kilograms),
        ]),
        throwsArgumentError,
      );
      final after = (await kitchen.readSnapshot()).items;
      expect(after.firstWhere((i) => i.name == 'Eggs').quantity, 2);
      expect(after.firstWhere((i) => i.name == 'Rice').quantity, 100);
      // A failed attempt leaves no receipt, so a corrected retry still runs.
      expect(
          await kitchen.consumeAll('meal-3', [
            KitchenConsumption(
                itemId: eggs.id, amount: 1, unit: KitchenUnit.count),
          ]),
          isTrue);
    });
  });

  group('AI planning copy and Dashboard summary', () {
    test('remote fields keep honest quantities for the Coach backend', () {
      final eggs = kitchenRemoteFields(stock('Eggs', 6, KitchenUnit.count));
      expect(eggs['quantity'], '6 count');
      expect(eggs['count'], 6);
      expect(eggs['weightGrams'], isNull);

      final rice = kitchenRemoteFields(stock('Rice', 2, KitchenUnit.pounds));
      expect(rice['weightGrams'], closeTo(907.185, 0.001));
      expect(rice['count'], isNull);

      final milk = kitchenRemoteFields(stock('Milk', 1, KitchenUnit.liters,
          brand: 'Fairlife', foodRecordId: 'off_9'));
      expect(milk['weightGrams'], isNull);
      expect(milk['volumeMilliliters'], 1000);
      expect(milk['brand'], 'Fairlife');
      expect(milk['foodRecordId'], 'off_9');
    });

    test('every change is mirrored, and an offline mirror catches up',
        () async {
      final mirror = FakeMirror()..online = false;
      final kitchen = KitchenRepository(MemoryKitchenStore(), mirror: mirror);
      addTearDown(kitchen.dispose);
      await kitchen.add(
          name: 'Eggs',
          quantity: 6,
          unit: KitchenUnit.count,
          area: StorageArea.fridge);
      expect(await kitchen.syncRemote(), isFalse);
      expect(mirror.calls, isEmpty);

      mirror.online = true;
      expect(await kitchen.syncRemote(), isTrue);
      expect(mirror.calls.last.single.name, 'Eggs');

      await kitchen.add(
          name: 'Rice',
          quantity: 1,
          unit: KitchenUnit.kilograms,
          area: StorageArea.pantry);
      await kitchen.syncRemote();
      expect(mirror.calls.last.map((item) => item.name),
          unorderedEquals(['Eggs', 'Rice']));

      final calls = mirror.calls.length;
      expect(await kitchen.syncRemote(), isTrue);
      expect(mirror.calls.length, calls, reason: 'nothing changed');
    });

    test('Dashboard summary counts low stock and grocery progress', () async {
      final kitchen = KitchenRepository(MemoryKitchenStore());
      final grocery = GroceryRepository(MemoryKitchenStore());
      addTearDown(kitchen.dispose);
      addTearDown(grocery.dispose);
      await kitchen.add(
          name: 'Milk',
          quantity: 50,
          unit: KitchenUnit.milliliters,
          area: StorageArea.fridge);
      final id = await grocery.add(
          name: 'Eggs', quantity: 12, unit: KitchenUnit.count);
      await grocery.add(name: 'Rice', quantity: 1, unit: KitchenUnit.kilograms);
      await grocery.markPurchased(id, 12, KitchenUnit.count);
      final summary =
          await KitchenSummaryService(kitchen: kitchen, grocery: grocery)
              .read();
      expect(summary.runningLowCount, 1);
      expect(summary.groceryProgress, 0.5);
      expect(summary.groceryRemaining, 1);
      expect(summary.isEmpty, isFalse);
    });
  });
}
