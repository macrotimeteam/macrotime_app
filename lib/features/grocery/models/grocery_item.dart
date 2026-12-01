import 'package:macro_time/features/kitchen/models/kitchen_item.dart';

enum GroceryCategory {
  produce('Produce', StorageArea.fridge),
  meatSeafood('Meat & Seafood', StorageArea.fridge),
  dairyEggs('Dairy & Eggs', StorageArea.fridge),
  bakery('Bakery', StorageArea.pantry),
  pantry('Pantry', StorageArea.pantry),
  frozen('Frozen', StorageArea.freezer),
  beverages('Beverages', StorageArea.pantry),
  other('Other', StorageArea.other);

  const GroceryCategory(this.label, this.suggestedArea);
  final String label;

  /// Where purchased items go in the Kitchen unless the user changes it.
  final StorageArea suggestedArea;
}

/// Where a grocery row came from.
enum GrocerySource { manual, deficit, lowStock }

/// One row on the grocery list.
///
/// [quantity]/[unit] are what the user planned to buy. When checked off,
/// [purchasedQuantity]/[purchasedUnit] record what was actually bought; that
/// actual amount is what moves into the Kitchen.
class GroceryItem {
  GroceryItem({
    required this.id,
    required String name,
    required this.quantity,
    required this.unit,
    this.category = GroceryCategory.other,
    this.source = GrocerySource.manual,
    this.purchasedQuantity,
    this.purchasedUnit,
    this.kitchenCredit = 0,
    this.foodRecordId,
    String? brand,
    this.note,
  })  : name = name.trim(),
        brand = brand == null || brand.trim().isEmpty ? null : brand.trim() {
    if (id.isEmpty || this.name.isEmpty) {
      throw ArgumentError('A grocery item needs an ID and name.');
    }
    _checkQuantity(quantity, unit);
    if (kitchenCredit != 0) _checkQuantity(kitchenCredit, unit);
    if ((purchasedQuantity == null) != (purchasedUnit == null)) {
      throw ArgumentError('Purchased amount and unit go together.');
    }
    if (purchasedQuantity != null) {
      _checkQuantity(purchasedQuantity!, purchasedUnit!);
    }
  }

  static void _checkQuantity(double quantity, KitchenUnit unit) {
    if (!quantity.isFinite || quantity <= 0) {
      throw ArgumentError('Quantity must be greater than zero.');
    }
    if (unit == KitchenUnit.count && quantity != quantity.roundToDouble()) {
      throw ArgumentError('Count must be a whole number.');
    }
  }

  final String id;
  final String name;
  final double quantity;
  final KitchenUnit unit;
  final GroceryCategory category;
  final GrocerySource source;
  final double? purchasedQuantity;
  final KitchenUnit? purchasedUnit;

  /// Amount already counted toward this row by an on-hand scan, in [unit].
  final double kitchenCredit;
  final String? foodRecordId;

  /// Brand of a specific packaged product, when one was chosen.
  final String? brand;
  final String? note;

  /// Checked off = in the cart with a known actual amount.
  bool get isPurchased => purchasedQuantity != null;

  String get quantityLabel => formatQuantity(quantity, unit);
  String? get purchasedLabel => purchasedQuantity == null
      ? null
      : formatQuantity(purchasedQuantity!, purchasedUnit!);

  /// ID of the Kitchen item this purchase becomes. Deterministic so a retried
  /// transfer cannot add the same purchase twice.
  String get kitchenItemId => 'grocery-$id';

  GroceryItem copyWith({
    String? name,
    double? quantity,
    KitchenUnit? unit,
    GroceryCategory? category,
    GrocerySource? source,
    String? note,
    double? kitchenCredit,
  }) =>
      GroceryItem(
        id: id,
        name: name ?? this.name,
        quantity: quantity ?? this.quantity,
        unit: unit ?? this.unit,
        category: category ?? this.category,
        source: source ?? this.source,
        purchasedQuantity: purchasedQuantity,
        purchasedUnit: purchasedUnit,
        kitchenCredit: kitchenCredit ?? this.kitchenCredit,
        foodRecordId: foodRecordId,
        brand: brand,
        note: note ?? this.note,
      );

  GroceryItem markPurchased(double quantity, KitchenUnit unit) => GroceryItem(
        id: id,
        name: name,
        quantity: this.quantity,
        unit: this.unit,
        category: category,
        source: source,
        purchasedQuantity: quantity,
        purchasedUnit: unit,
        kitchenCredit: kitchenCredit,
        foodRecordId: foodRecordId,
        brand: brand,
        note: note,
      );

  GroceryItem unmarkPurchased() => GroceryItem(
        id: id,
        name: name,
        quantity: quantity,
        unit: unit,
        category: category,
        source: source,
        kitchenCredit: kitchenCredit,
        foodRecordId: foodRecordId,
        brand: brand,
        note: note,
      );

  /// The Kitchen item created when this purchase is put away.
  KitchenItem toKitchenItem({StorageArea? area}) {
    if (!isPurchased) {
      throw StateError('Only purchased items can move into the Kitchen.');
    }
    return KitchenItem(
      id: kitchenItemId,
      name: name,
      quantity: purchasedQuantity!,
      unit: purchasedUnit!,
      area: area ?? category.suggestedArea,
      foodRecordId: foodRecordId,
      brand: brand,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'quantity': quantity,
        'unit': unit.name,
        'category': category.name,
        'source': source.name,
        'purchasedQuantity': purchasedQuantity,
        'purchasedUnit': purchasedUnit?.name,
        if (kitchenCredit > 0) 'kitchenCredit': kitchenCredit,
        'foodRecordId': foodRecordId,
        if (brand != null) 'brand': brand,
        'note': note,
      };

  factory GroceryItem.fromJson(Map<String, dynamic> json) => GroceryItem(
        id: json['id'] as String,
        name: json['name'] as String,
        quantity: (json['quantity'] as num).toDouble(),
        unit: KitchenUnit.values.byName(json['unit'] as String),
        category: GroceryCategory.values.byName(json['category'] as String),
        source: GrocerySource.values.byName(json['source'] as String),
        purchasedQuantity: (json['purchasedQuantity'] as num?)?.toDouble(),
        purchasedUnit: json['purchasedUnit'] == null
            ? null
            : KitchenUnit.values.byName(json['purchasedUnit'] as String),
        foodRecordId: json['foodRecordId'] as String?,
        kitchenCredit: (json['kitchenCredit'] as num?)?.toDouble() ?? 0,
        brand: json['brand'] as String?,
        note: json['note'] as String?,
      );
}

/// Immutable view of the grocery list.
class GroceryListSnapshot {
  GroceryListSnapshot(Iterable<GroceryItem> items)
      : items = List.unmodifiable(items);

  final List<GroceryItem> items;

  int get total => items.length;
  int get purchasedCount => items.where((item) => item.isPurchased).length;
  int get remainingCount => total - purchasedCount;
  bool get isEmpty => items.isEmpty;
  bool get isComplete => items.isNotEmpty && remainingCount == 0;

  /// 0.0–1.0 share of the list in the cart.
  double get progress => total == 0 ? 0 : purchasedCount / total;

  List<GroceryItem> inCategory(GroceryCategory category) =>
      List.unmodifiable(items.where((item) => item.category == category));
}
