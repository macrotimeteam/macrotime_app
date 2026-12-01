import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:macro_time/features/kitchen/services/kitchen_matcher.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class KitchenStore {
  Future<String?> read();
  Future<void> write(String value);
}

/// Device-local storage for the preview without a signed-in account.
class PreferencesKitchenStore implements KitchenStore {
  PreferencesKitchenStore([this._key = 'macro_time.kitchen.inventory.v1']);

  final SharedPreferencesAsync _preferences = SharedPreferencesAsync();
  final String _key;

  @override
  Future<String?> read() => _preferences.getString(_key);

  @override
  Future<void> write(String value) => _preferences.setString(_key, value);
}

/// Creates an unguessable local ID.
String newLocalId() {
  final random = Random.secure();
  return List.generate(
      16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

/// One amount to take from one Kitchen item, in any unit of the item's
/// dimension.
class KitchenConsumption {
  KitchenConsumption({
    required this.itemId,
    required this.amount,
    required this.unit,
  }) {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError('Amount used must be positive.');
    }
  }

  final String itemId;
  final double amount;
  final KitchenUnit unit;
}

/// Result of putting purchases away.
class PurchaseReceipt {
  const PurchaseReceipt({
    required this.added,
    required this.merged,
    required this.alreadyReceived,
  });

  /// New Kitchen rows.
  final int added;

  /// Purchases added onto an existing row for the same food.
  final int merged;

  /// Purchases already put away by an earlier (retried) attempt.
  final int alreadyReceived;
}

/// In-memory form of the stored document.
class _KitchenDocument {
  _KitchenDocument(this.items, this.receipts);
  final List<KitchenItem> items;

  /// IDs of purchases and usages already applied, so retries are no-ops.
  final List<String> receipts;
}

class KitchenRepository implements KitchenSnapshotProvider {
  KitchenRepository(this._store);

  static final shared = KitchenRepository(PreferencesKitchenStore());

  /// Most recent operation IDs remembered for duplicate protection.
  static const maxReceipts = 300;

  final KitchenStore _store;
  final _changes = StreamController<KitchenSnapshot>.broadcast();
  // Create futures only when an operation starts. A constructor-time future
  // can belong to a different async/test clock from the screen that reads it.
  Future<void>? _queue;

  @override
  Stream<KitchenSnapshot> get snapshots => _changes.stream;

  Future<_KitchenDocument> _read() async {
    final raw = await _store.read();
    if (raw == null) return _KitchenDocument([], []);
    final document = jsonDecode(raw) as Map<String, dynamic>;
    if (document['version'] != 1) {
      throw const FormatException('Unsupported Kitchen inventory version.');
    }
    final items = (document['items'] as List)
        .map((json) => KitchenItem.fromJson(json as Map<String, dynamic>))
        .toList();
    if (items.map((item) => item.id).toSet().length != items.length) {
      throw const FormatException('Duplicate Kitchen item IDs.');
    }
    final receipts = [
      for (final id in document['receipts'] as List? ?? const []) id as String
    ];
    return _KitchenDocument(items, receipts);
  }

  @override
  Future<KitchenSnapshot> readSnapshot() async {
    final pending = _queue;
    if (pending != null) {
      await pending;
    }
    final document = await _read();
    return KitchenSnapshot(document.items, receipts: document.receipts);
  }

  /// Serializes read-modify-write operations so fast taps cannot lose updates.
  /// Nothing is written when [change] throws.
  Future<T> _mutate<T>(T Function(_KitchenDocument) change) {
    final operation = (_queue ?? Future<void>.value()).then((_) async {
      final document = await _read();
      final result = change(document);
      final receipts = document.receipts.length > maxReceipts
          ? document.receipts.sublist(document.receipts.length - maxReceipts)
          : document.receipts;
      await _store.write(jsonEncode({
        'version': 1,
        'items': document.items.map((item) => item.toJson()).toList(),
        if (receipts.isNotEmpty) 'receipts': receipts,
      }));
      _changes.add(KitchenSnapshot(document.items, receipts: receipts));
      return result;
    });
    _queue =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  Future<void> add({
    required String name,
    required double quantity,
    required KitchenUnit unit,
    required StorageArea area,
    String? foodRecordId,
    String? brand,
    String? foodType,
    String? preparationState,
  }) {
    final item = KitchenItem(
        id: newLocalId(),
        name: name,
        quantity: quantity,
        unit: unit,
        area: area,
        foodRecordId: foodRecordId,
        brand: brand,
        foodType: foodType,
        preparationState: preparationState);
    return _mutate((document) => document.items.add(item));
  }

  Future<void> update(KitchenItem item) => _mutate((document) {
        final index =
            document.items.indexWhere((existing) => existing.id == item.id);
        if (index < 0) throw StateError('This item no longer exists.');
        document.items[index] = item;
      });

  /// Records a measured total in one storage area. Repeating the same scan
  /// updates the existing stock entry instead of adding another package.
  Future<double> recordOnHand(KitchenItem measured) => _mutate((document) {
        const matcher = KitchenMatcher();
        final requirement = IngredientRequirement(
          name: measured.name,
          amount: measured.quantity,
          unit: measured.unit,
          foodRecordId: measured.foodRecordId,
          brand: measured.brand,
        );
        var index =
            document.items.indexWhere((item) => _sameStock(item, measured));
        if (index < 0) {
          index = document.items.indexWhere((item) =>
              item.area == measured.area &&
              matcher.confidenceFor(requirement, item).isResolved);
        }
        if (index < 0) {
          document.items.add(measured);
        } else {
          final previous = document.items[index];
          document.items[index] = KitchenItem(
            id: previous.id,
            name: previous.name,
            quantity: measured.quantity,
            unit: measured.unit,
            area: previous.area,
            foodRecordId: previous.foodRecordId ?? measured.foodRecordId,
            brand: previous.brand ?? measured.brand,
            foodType: previous.foodType ?? measured.foodType,
            preparationState:
                previous.preparationState ?? measured.preparationState,
          );
        }
        return matcher.match(requirement, document.items).availableAmount ??
            measured.quantity;
      });

  Future<void> remove(String id) => _mutate(
      (document) => document.items.removeWhere((item) => item.id == id));

  /// Adds [newItems] in one write, skipping any whose ID already exists.
  /// Returns how many items were actually added.
  Future<int> addAllIfAbsent(Iterable<KitchenItem> newItems) {
    final pending = newItems.toList();
    return _mutate((document) {
      var added = 0;
      final ids = document.items.map((item) => item.id).toSet();
      for (final item in pending) {
        if (ids.add(item.id)) {
          document.items.add(item);
          added++;
        }
      }
      return added;
    });
  }

  /// Puts purchased food away in one write.
  ///
  /// Each purchase's [KitchenItem.id] is its receipt ID (Grocery uses
  /// `grocery-<row id>`). A purchase is added onto an existing row for the
  /// same food — same FoodRecord, or same name, brand and state when neither
  /// is linked — in the same storage area and a convertible unit; otherwise
  /// it becomes a new row. Already-received purchases are skipped, so a
  /// retried transfer never adds food twice.
  Future<PurchaseReceipt> receivePurchases(Iterable<KitchenItem> purchases) {
    final pending = purchases.toList();
    return _mutate((document) {
      var added = 0, merged = 0, already = 0;
      final receipts = document.receipts.toSet();
      for (final purchase in pending) {
        if (receipts.contains(purchase.id) ||
            document.items.any((item) => item.id == purchase.id)) {
          already++;
          continue;
        }
        final index =
            document.items.indexWhere((item) => _sameStock(item, purchase));
        if (index < 0) {
          document.items.add(purchase);
          added++;
        } else {
          final existing = document.items[index];
          final extra =
              purchase.unit.convert(purchase.quantity, existing.unit)!;
          document.items[index] = existing.copyWith(
              quantity: roundQuantity(existing.quantity + extra));
          merged++;
        }
        receipts.add(purchase.id);
        document.receipts.add(purchase.id);
      }
      return PurchaseReceipt(
          added: added, merged: merged, alreadyReceived: already);
    });
  }

  static bool _sameStock(KitchenItem existing, KitchenItem incoming) {
    if (existing.area != incoming.area ||
        !incoming.unit.canConvertTo(existing.unit)) {
      return false;
    }
    final a = existing.foodRecordId, b = incoming.foodRecordId;
    if (a != null || b != null) return a == b;
    return (existing.brand?.toLowerCase() ?? '') ==
            (incoming.brand?.toLowerCase() ?? '') &&
        KitchenMatcher.itemStateOf(existing) ==
            KitchenMatcher.itemStateOf(incoming) &&
        KitchenMatcher.identityKey(existing.name) ==
            KitchenMatcher.identityKey(incoming.name);
  }

  /// Uses part of an item (cooking, eating, a planned meal).
  ///
  /// [amount] may be in any unit of the same dimension as the item; it is
  /// converted into the item's own unit, which never changes. Using everything
  /// removes the item. Using more than is on hand, a different kind of unit,
  /// or a fractional count is rejected rather than guessed.
  Future<void> consume(String id, double amount, KitchenUnit unit) {
    if (!amount.isFinite || amount <= 0) {
      return Future.error(ArgumentError('Amount used must be positive.'));
    }
    return _mutate((document) => _take(document.items,
        KitchenConsumption(itemId: id, amount: amount, unit: unit)));
  }

  /// Applies several uses at once — all of them or none.
  ///
  /// [operationId] identifies the action (for example a logged meal). Running
  /// the same operation again returns false without using anything, so a
  /// retried or double-tapped "cook this" never removes food twice.
  Future<bool> consumeAll(
      String operationId, Iterable<KitchenConsumption> uses) {
    final pending = uses.toList();
    if (operationId.trim().isEmpty) {
      return Future.error(ArgumentError('An operation ID is required.'));
    }
    final receipt = 'use-$operationId';
    return _mutate((document) {
      if (document.receipts.contains(receipt)) return false;
      // Work on a copy so a rejected use leaves every item untouched.
      final items = document.items.toList();
      for (final use in pending) {
        _take(items, use);
      }
      document.items
        ..clear()
        ..addAll(items);
      document.receipts.add(receipt);
      return true;
    });
  }

  static void _take(List<KitchenItem> items, KitchenConsumption use) {
    final index = items.indexWhere((item) => item.id == use.itemId);
    if (index < 0) throw StateError('This item no longer exists.');
    final item = items[index];
    final used = use.unit.convert(use.amount, item.unit);
    if (used == null) {
      throw ArgumentError(
          '${item.name} is tracked in ${item.unit.label}; use a matching unit.');
    }
    final left = roundQuantity(item.quantity - used);
    if (left < 0) {
      throw ArgumentError('Only ${item.quantityLabel} of ${item.name} left.');
    }
    if (left == 0) {
      items.removeAt(index);
    } else {
      items[index] = item.copyWith(quantity: left);
    }
  }

  Future<void> dispose() => _changes.close();
}
