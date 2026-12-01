import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';

class TransferResult {
  const TransferResult({
    required this.moved,
    required this.alreadyInKitchen,
    this.merged = 0,
  });

  /// Purchases newly put away (new rows plus [merged] ones).
  final int moved;

  /// Of [moved], purchases added onto food already in the Kitchen.
  final int merged;

  /// Purchases that were already in the Kitchen from an earlier attempt.
  final int alreadyInKitchen;

  int get total => moved + alreadyInKitchen;
}

/// Moves checked-off grocery items into the Kitchen with the quantity that was
/// actually purchased.
///
/// A purchase of food already in the same storage area is added onto that
/// row (so "Eggs" stays one row); anything else becomes a new row.
///
/// Duplicate-safe: each purchase has a deterministic receipt ID
/// ([GroceryItem.kitchenItemId]). The Kitchen write happens first; the grocery
/// rows are removed second. If the second step fails, retrying skips the
/// purchases already received instead of adding them again.
class PurchaseTransferService {
  PurchaseTransferService({
    required KitchenRepository kitchen,
    required GroceryRepository grocery,
  })  : _kitchen = kitchen,
        _grocery = grocery;

  final KitchenRepository _kitchen;
  final GroceryRepository _grocery;

  /// Transfers every purchased item, or only [ids] when given.
  /// [areaFor] lets the UI override the category's suggested storage area.
  Future<TransferResult> transferPurchased({
    Iterable<String>? ids,
    StorageArea Function(GroceryItem)? areaFor,
  }) async {
    final only = ids?.toSet();
    final purchased = (await _grocery.readSnapshot())
        .items
        .where((item) => item.isPurchased)
        .where((item) => only == null || only.contains(item.id))
        .toList();
    if (purchased.isEmpty) {
      return const TransferResult(moved: 0, alreadyInKitchen: 0);
    }
    final receipt = await _kitchen.receivePurchases([
      for (final item in purchased)
        item.toKitchenItem(area: areaFor?.call(item))
    ]);
    await _grocery.removeAll(purchased.map((item) => item.id));
    return TransferResult(
      moved: receipt.added + receipt.merged,
      merged: receipt.merged,
      alreadyInKitchen: receipt.alreadyReceived,
    );
  }
}
