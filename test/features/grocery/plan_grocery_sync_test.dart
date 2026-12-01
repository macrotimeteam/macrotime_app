import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/services/coach_meal_log.dart';
import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/grocery/services/plan_grocery_sync.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/memory_meal_log_storage.dart';

import '../kitchen/kitchen_repository_test.dart' show MemoryKitchenStore;

Map<String, Object> ingredient(String name, int amount, String unit) =>
    {'name': name, 'amount': amount, 'unit': unit};

Map<String, Object> meal(String slot, List<Map<String, Object>> ingredients) =>
    {
      'name': '$slot bowl',
      'slot': slot,
      'serving': '1 bowl',
      'ingredients': ingredients,
      'instructions': ['Prepare the ingredients.'],
      'nutrition': {'calories': 200, 'protein': 12, 'carbs': 30, 'fat': 4},
    };

MealPlanPreview plan(String id, List<Map<String, Object>> meals) =>
    MealPlanPreview.fromJson({'schemaVersion': 1, 'meals': meals}, id: id);

void main() {
  late MealLogRepository meals;
  late KitchenRepository kitchen;
  late GroceryRepository grocery;
  late MemoryKitchenStore groceryStore;
  late CoachMealLog coach;
  late PlanGrocerySync sync;

  setUp(() {
    meals = MealLogRepository(MemoryMealLogStorage());
    kitchen = KitchenRepository(MemoryKitchenStore());
    groceryStore = MemoryKitchenStore();
    grocery = GroceryRepository(groceryStore);
    sync = PlanGrocerySync(
      openMeals: () async => meals,
      kitchen: kitchen,
      grocery: grocery,
    );
    coach = CoachMealLog(
      open: () async => meals,
      planGroceries: sync,
    );
    addTearDown(kitchen.dispose);
    addTearDown(grocery.dispose);
  });

  test('saving aggregates shortages and replaces rows when a plan changes',
      () async {
    await kitchen.add(
        name: 'Rice',
        quantity: 80,
        unit: KitchenUnit.grams,
        area: StorageArea.pantry);
    await kitchen.add(
        name: 'Eggs',
        quantity: 4,
        unit: KitchenUnit.count,
        area: StorageArea.fridge);
    final manual =
        await grocery.add(name: 'Rice', quantity: 50, unit: KitchenUnit.grams);
    final first = plan('first', [
      meal('breakfast',
          [ingredient('Rice', 100, 'g'), ingredient('Egg', 2, 'count')]),
      meal('dinner', [ingredient('Rice', 200, 'g')]),
    ]);
    expect((await grocery.readSnapshot()).items.single.id, manual);

    await coach.saveReviewedPlan(first);
    var rows = (await grocery.readSnapshot()).items;
    final generated =
        rows.singleWhere((row) => row.source == GrocerySource.deficit);
    expect(generated.name, 'Rice');
    expect(generated.quantityLabel, '170 g');
    await coach.saveReviewedPlan(first);
    rows = (await grocery.readSnapshot()).items;
    expect(rows.map((row) => row.id), [manual, generated.id]);

    await coach.saveReviewedPlan(plan('replacement', [
      meal('dinner', [ingredient('Spinach', 90, 'g')]),
    ]));
    rows = (await grocery.readSnapshot()).items;
    expect(rows.map((row) => row.name), ['Rice', 'Spinach']);
    expect(rows.first.quantityLabel, '50 g');
    expect(rows.last.quantityLabel, '90 g');
    expect((await kitchen.readSnapshot()).items.first.quantityLabel, '80 g');
  });

  test('a Grocery write failure can be retried without duplicating saved meals',
      () async {
    final preview = plan('retry', [
      meal('lunch', [ingredient('Tomato', 200, 'g')])
    ]);
    groceryStore.failWrite = true;
    await expectLater(coach.saveReviewedPlan(preview),
        throwsA(isA<PlanGrocerySyncFailure>()));
    expect(
        (await meals.loadUpcomingPlannedMeals(DateTime.now())).single.foodName,
        'lunch bowl');
    expect((await grocery.readSnapshot()).isEmpty, isTrue);

    groceryStore.failWrite = false;
    await coach.saveReviewedPlan(preview);
    expect(await meals.loadUpcomingPlannedMeals(DateTime.now()), hasLength(1));
    expect((await grocery.readSnapshot()).items.single.quantityLabel, '200 g');
  });

  test('a measured Kitchen amount reduces an already saved plan shortage',
      () async {
    await kitchen.add(
        name: 'Rice',
        quantity: 100,
        unit: KitchenUnit.grams,
        area: StorageArea.pantry);
    await coach.saveReviewedPlan(plan('on-hand', [
      meal('dinner', [ingredient('Rice', 300, 'g')]),
    ]));
    final shortage = (await grocery.readSnapshot()).items.single;
    expect(shortage.quantity, 200);

    Future<void> record(double amount) async {
      await kitchen.recordOnHand(KitchenItem(
        id: newLocalId(),
        name: shortage.name,
        quantity: amount,
        unit: KitchenUnit.grams,
        area: StorageArea.pantry,
      ));
      await sync.sync();
    }

    await record(225);
    expect((await grocery.readSnapshot()).items.single.quantity, 75);
    await record(225);
    expect((await grocery.readSnapshot()).items.single.quantity, 75);
    expect((await kitchen.readSnapshot()).items.single.quantity, 225);
    await record(300);
    expect((await grocery.readSnapshot()).items, isEmpty);
  });
}
