import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';

class MemoryKitchenStore implements KitchenStore {
  String? value;
  bool failWrite = false;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async {
    if (failWrite) throw StateError('Storage unavailable');
    this.value = value;
  }
}

void main() {
  late MemoryKitchenStore store;
  late KitchenRepository repository;
  setUp(() {
    store = MemoryKitchenStore();
    repository = KitchenRepository(store);
  });
  tearDown(() => repository.dispose());

  test('all storage areas persist and snapshot is available without UI',
      () async {
    for (final area in StorageArea.values) {
      await repository.add(
          name: area.label, quantity: 2, unit: KitchenUnit.count, area: area);
    }
    final reopened = KitchenRepository(store);
    addTearDown(reopened.dispose);
    KitchenSnapshotProvider provider = reopened;
    final snapshot = await provider.readSnapshot();
    expect(snapshot.items, hasLength(4));
    for (final area in StorageArea.values) {
      expect(snapshot.inArea(area).single.quantity, 2);
    }
    expect(() => snapshot.items.clear(), throwsUnsupportedError);
  });

  test('quantity edits and moves preserve identity, units and food reference',
      () async {
    await repository.add(
        name: 'Rice',
        quantity: 125.5,
        unit: KitchenUnit.grams,
        area: StorageArea.pantry,
        foodRecordId: 'food-rice');
    final before = (await repository.readSnapshot()).items.single;
    await repository.update(KitchenItem(
        id: before.id,
        name: before.name,
        quantity: 60.25,
        unit: before.unit,
        area: StorageArea.freezer,
        foodRecordId: before.foodRecordId));
    final after = (await repository.readSnapshot()).items.single;
    expect(after.id, before.id);
    expect(after.quantity, 60.25);
    expect(after.unit, KitchenUnit.grams);
    expect(after.area, StorageArea.freezer);
    expect(after.foodRecordId, 'food-rice');
  });

  test('removing one of two identically named foods preserves the other',
      () async {
    await repository.add(
        name: 'Milk',
        quantity: 1,
        unit: KitchenUnit.liters,
        area: StorageArea.fridge);
    await repository.add(
        name: 'Milk',
        quantity: 2,
        unit: KitchenUnit.liters,
        area: StorageArea.fridge);
    final before = (await repository.readSnapshot()).items;
    expect(before[0].id, isNot(before[1].id));
    await repository.remove(before[0].id);
    final remaining = (await repository.readSnapshot()).items.single;
    expect(remaining.id, before[1].id);
    expect(remaining.quantity, 2);
  });

  test('concurrent adds do not overwrite each other', () async {
    await Future.wait(List.generate(
        10,
        (index) => repository.add(
            name: 'Food $index',
            quantity: 1,
            unit: KitchenUnit.count,
            area: StorageArea.pantry)));
    expect((await repository.readSnapshot()).items, hasLength(10));
  });

  test('storage failure preserves existing data and later writes recover',
      () async {
    await repository.add(
        name: 'Eggs',
        quantity: 6,
        unit: KitchenUnit.count,
        area: StorageArea.fridge);
    final saved = store.value;
    store.failWrite = true;
    await expectLater(
        repository.remove((await repository.readSnapshot()).items.single.id),
        throwsStateError);
    expect(store.value, saved);
    store.failWrite = false;
    await repository.add(
        name: 'Apple',
        quantity: 1,
        unit: KitchenUnit.count,
        area: StorageArea.pantry);
    expect((await repository.readSnapshot()).items, hasLength(2));
  });

  test('corrupt data is reported and never silently replaced', () async {
    store.value = 'not JSON';
    await expectLater(repository.readSnapshot(), throwsFormatException);
    await expectLater(
        repository.add(
            name: 'Apple',
            quantity: 1,
            unit: KitchenUnit.count,
            area: StorageArea.pantry),
        throwsFormatException);
    expect(store.value, 'not JSON');
  });

  test('snapshot stream publishes only successfully saved changes', () async {
    final next = repository.snapshots.first;
    await repository.add(
        name: 'Apple',
        quantity: 1,
        unit: KitchenUnit.count,
        area: StorageArea.pantry);
    expect((await next).items.single.name, 'Apple');
  });

  test('invalid quantities are rejected without guessing count weight', () {
    for (final quantity in [0.0, -1.0, double.nan, double.infinity, 1.5]) {
      expect(
          () => KitchenItem(
              id: 'a',
              name: 'Egg',
              quantity: quantity,
              unit: KitchenUnit.count,
              area: StorageArea.fridge),
          throwsArgumentError);
    }
    final item = KitchenItem(
        id: 'a',
        name: 'Egg',
        quantity: 3,
        unit: KitchenUnit.count,
        area: StorageArea.fridge);
    expect(item.quantityLabel, '3 count');
    expect(item.toJson().containsKey('weight'), isFalse);
  });
}
