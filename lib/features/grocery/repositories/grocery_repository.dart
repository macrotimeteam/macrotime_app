import 'dart:async';
import 'dart:convert';

import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/kitchen/services/deficit_calculator.dart';
import 'package:macro_time/features/kitchen/services/kitchen_matcher.dart';

/// Device-local grocery list, using the same serialized read-modify-write
/// approach as [KitchenRepository].
class GroceryRepository {
  GroceryRepository(this._store);

  static final shared =
      GroceryRepository(PreferencesKitchenStore('macro_time.grocery.list.v1'));

  final KitchenStore _store;
  final _changes = StreamController<GroceryListSnapshot>.broadcast();
  Future<void>? _queue;

  Stream<GroceryListSnapshot> get snapshots => _changes.stream;

  Future<GroceryListSnapshot> _read() async {
    final raw = await _store.read();
    if (raw == null) return GroceryListSnapshot([]);
    final document = jsonDecode(raw) as Map<String, dynamic>;
    if (document['version'] != 1) {
      throw const FormatException('Unsupported grocery list version.');
    }
    final items = (document['items'] as List)
        .map((json) => GroceryItem.fromJson(json as Map<String, dynamic>))
        .toList();
    if (items.map((item) => item.id).toSet().length != items.length) {
      throw const FormatException('Duplicate grocery item IDs.');
    }
    return GroceryListSnapshot(items);
  }

  Future<GroceryListSnapshot> readSnapshot() async {
    final pending = _queue;
    if (pending != null) await pending;
    return _read();
  }

  Future<T> _mutate<T>(T Function(List<GroceryItem>) change) {
    final operation = (_queue ?? Future<void>.value()).then((_) async {
      final items = (await _read()).items.toList();
      final result = change(items);
      await _store.write(jsonEncode({
        'version': 1,
        'items': items.map((item) => item.toJson()).toList(),
      }));
      _changes.add(GroceryListSnapshot(items));
      return result;
    });
    _queue =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  /// Adds an item, or merges it into an unpurchased row for the same food
  /// with a compatible unit (quantities are added). Returns the row's ID.
  Future<String> add({
    required String name,
    required double quantity,
    required KitchenUnit unit,
    GroceryCategory category = GroceryCategory.other,
    GrocerySource source = GrocerySource.manual,
    String? foodRecordId,
    String? brand,
    String? note,
  }) {
    final item = GroceryItem(
      id: newLocalId(),
      name: name,
      quantity: quantity,
      unit: unit,
      category: category,
      source: source,
      foodRecordId: foodRecordId,
      brand: brand,
      note: note,
    );
    return _mutate((items) => _merge(items, item, sum: true));
  }

  /// Adds recipe/plan deficits. Re-adding the same deficits is idempotent: an
  /// existing row keeps the larger of the two amounts instead of doubling.
  Future<int> addDeficits(
    Iterable<GroceryDeficit> deficits, {
    GroceryCategory Function(GroceryDeficit)? categoryFor,
  }) {
    final rows = [
      for (final deficit in deficits)
        if (deficit.deficit > 0)
          GroceryItem(
            id: newLocalId(),
            name: deficit.name,
            quantity: deficit.unit == KitchenUnit.count
                ? deficit.deficit.ceilToDouble()
                : deficit.deficit,
            unit: deficit.unit,
            category: categoryFor?.call(deficit) ?? GroceryCategory.other,
            source: GrocerySource.deficit,
            foodRecordId: deficit.requirement.foodRecordId,
            brand: deficit.requirement.brand,
            note: deficit.note,
          ),
    ];
    return _mutate((items) {
      for (final row in rows) {
        _merge(items, row, sum: false);
      }
      return rows.length;
    });
  }

  String _merge(List<GroceryItem> items, GroceryItem item,
      {required bool sum}) {
    final key = KitchenMatcher.identityKey(item.name);
    final brand = item.brand?.toLowerCase();
    final index = items.indexWhere((existing) =>
        !existing.isPurchased &&
        existing.unit.canConvertTo(item.unit) &&
        (item.foodRecordId != null && existing.foodRecordId != null
            ? existing.foodRecordId == item.foodRecordId
            : KitchenMatcher.identityKey(existing.name) == key &&
                existing.brand?.toLowerCase() == brand));
    if (index < 0) {
      items.add(item);
      return item.id;
    }
    final existing = items[index];
    final incoming = item.unit.convert(item.quantity, existing.unit)!;
    var quantity = sum
        ? roundQuantity(existing.quantity + incoming)
        : (incoming > existing.quantity ? incoming : existing.quantity);
    if (existing.unit == KitchenUnit.count) quantity = quantity.ceilToDouble();
    items[index] = existing.copyWith(quantity: quantity);
    return existing.id;
  }

  /// Replaces only unchecked, plan-generated rows. Count food in the cart
  /// and food already on the shopping list before creating another row.
  Future<void> syncPlanDeficits(
    List<IngredientRequirement> requirements,
    KitchenSnapshot kitchen,
  ) =>
      _mutate((items) {
        final previous = items
            .where((item) =>
                item.source == GrocerySource.deficit && !item.isPurchased)
            .toList();
        items.removeWhere(previous.contains);
        final available = [
          ...kitchen.items,
          for (final row in items)
            if (!row.isPurchased ||
                !kitchen.hasReceipt(row.kitchenItemId) &&
                    !kitchen.items.any((item) => item.id == row.kitchenItemId))
              KitchenItem(
                id: 'listed-${row.id}',
                name: row.name,
                quantity: row.purchasedQuantity ?? row.quantity,
                unit: row.purchasedUnit ?? row.unit,
                area: row.category.suggestedArea,
                foodRecordId: row.foodRecordId,
                brand: row.brand,
              ),
        ];
        final deficits =
            const DeficitCalculator().calculate(requirements, available);
        for (final deficit in deficits) {
          final index = previous.indexWhere((row) =>
              deficit.unit.canConvertTo(row.unit) &&
              (deficit.requirement.foodRecordId != null &&
                      row.foodRecordId != null
                  ? deficit.requirement.foodRecordId == row.foodRecordId
                  : KitchenMatcher.identityKey(deficit.name) ==
                      KitchenMatcher.identityKey(row.name)));
          final old = index < 0 ? null : previous.removeAt(index);
          final quantity = deficit.unit == KitchenUnit.count
              ? deficit.deficit.ceilToDouble()
              : deficit.deficit;
          items.add(GroceryItem(
            id: old?.id ?? newLocalId(),
            name: deficit.name,
            quantity: quantity,
            unit: deficit.unit,
            category: old?.category ?? GroceryCategory.other,
            source: GrocerySource.deficit,
            foodRecordId: deficit.requirement.foodRecordId,
            brand: deficit.requirement.brand,
            note: deficit.needsReview ? deficit.note : null,
          ));
        }
      });

  /// Applies an absolute on-hand amount to an unchecked shopping row.
  Future<void> coverWithKitchenStock(
          String id, double total, KitchenUnit unit) =>
      _mutate((items) {
        final index = items.indexWhere((item) => item.id == id);
        if (index < 0 || items[index].isPurchased) return;
        final item = items[index];
        final amount = unit.convert(total, item.unit);
        if (amount == null) throw StateError('The shopping unit changed.');
        final remaining =
            roundQuantity(item.quantity + item.kitchenCredit - amount);
        if (remaining <= 0) {
          items.removeAt(index);
        } else {
          items[index] =
              item.copyWith(quantity: remaining, kitchenCredit: amount);
        }
      });

  Future<void> update(GroceryItem item) => _mutate((items) {
        final index = items.indexWhere((existing) => existing.id == item.id);
        if (index < 0) throw StateError('This grocery item no longer exists.');
        items[index] = item;
      });

  Future<void> remove(String id) =>
      _mutate((items) => items.removeWhere((item) => item.id == id));

  /// Checks an item off with the amount actually bought.
  Future<void> markPurchased(String id, double quantity, KitchenUnit unit) =>
      _mutate((items) {
        final index = items.indexWhere((item) => item.id == id);
        if (index < 0) throw StateError('This grocery item no longer exists.');
        items[index] = items[index].markPurchased(quantity, unit);
      });

  Future<void> unmarkPurchased(String id) => _mutate((items) {
        final index = items.indexWhere((item) => item.id == id);
        if (index < 0) throw StateError('This grocery item no longer exists.');
        items[index] = items[index].unmarkPurchased();
      });

  Future<void> removeAll(Iterable<String> ids) {
    final remove = ids.toSet();
    return _mutate((items) => items.removeWhere((i) => remove.contains(i.id)));
  }

  Future<void> dispose() => _changes.close();
}
