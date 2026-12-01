enum StorageArea {
  pantry('Pantry'),
  fridge('Fridge'),
  freezer('Freezer'),
  other('Other');

  const StorageArea(this.label);
  final String label;
}

/// What a unit measures. Units only convert within the same dimension; a count
/// is never turned into a weight or volume.
enum UnitDimension { count, mass, volume }

enum KitchenUnit {
  count('count', UnitDimension.count, 1),
  grams('g', UnitDimension.mass, 1),
  kilograms('kg', UnitDimension.mass, 1000),
  ounces('oz', UnitDimension.mass, 28.349523125),
  pounds('lb', UnitDimension.mass, 453.59237),
  milliliters('mL', UnitDimension.volume, 1),
  liters('L', UnitDimension.volume, 1000);

  const KitchenUnit(this.label, this.dimension, this._baseFactor);
  final String label;
  final UnitDimension dimension;

  /// Size of one unit in its dimension's base unit (count, g, or mL).
  final double _baseFactor;

  bool canConvertTo(KitchenUnit other) => dimension == other.dimension;

  /// Converts [amount] of this unit into [target]. Returns null when the units
  /// measure different things, so callers cannot silently mix them.
  double? convert(double amount, KitchenUnit target) {
    if (!canConvertTo(target)) return null;
    if (target == this) return amount;
    return roundQuantity(amount * _baseFactor / target._baseFactor);
  }
}

/// Removes floating-point noise (e.g. 0.30000000000000004) from quantities.
double roundQuantity(double value) => (value * 1000).roundToDouble() / 1000;

String formatQuantity(double quantity, KitchenUnit unit) =>
    '${quantity == quantity.roundToDouble() ? quantity.toInt() : quantity} ${unit.label}';

/// Food Database types a Kitchen item can be linked to (Julian's FoodRecord).
abstract final class KitchenFoodType {
  static const packaged = 'packaged';
  static const generic = 'generic';
  static const restaurant = 'restaurant';
  static const values = {packaged, generic, restaurant};
}

String? _clean(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// User-entered quantity in its original unit. No inferred weight/conversions.
class KitchenItem {
  KitchenItem({
    required this.id,
    required String name,
    required this.quantity,
    required this.unit,
    required this.area,
    this.foodRecordId,
    String? brand,
    this.foodType,
    this.preparationState,
  })  : name = name.trim(),
        brand = _clean(brand) {
    if (id.isEmpty ||
        this.name.isEmpty ||
        !quantity.isFinite ||
        quantity <= 0) {
      throw ArgumentError('An item needs an ID, name and positive quantity.');
    }
    if (unit == KitchenUnit.count && quantity != quantity.roundToDouble()) {
      throw ArgumentError('Count must be a whole number.');
    }
    if (foodType != null && !KitchenFoodType.values.contains(foodType)) {
      throw ArgumentError('Unknown food type.');
    }
  }

  final String id;
  final String name;
  final double quantity;
  final KitchenUnit unit;
  final StorageArea area;

  /// Canonical identity supplied by Food Database when available.
  final String? foodRecordId;

  /// Brand of a linked packaged product. Brand words are not treated as part
  /// of the food's identity when matching against a generic ingredient.
  final String? brand;

  /// [KitchenFoodType] of the linked FoodRecord, when linked.
  final String? foodType;

  /// 'raw' or 'cooked' from the linked FoodRecord, when known.
  final String? preparationState;

  bool get isLinked => foodRecordId != null;

  String get quantityLabel => formatQuantity(quantity, unit);

  /// Conservative "running low" hint for Kitchen and Dashboard summaries.
  bool get isLowStock => switch (unit) {
        KitchenUnit.count => quantity <= 1,
        _ => (unit.convert(
                    quantity,
                    unit.dimension == UnitDimension.mass
                        ? KitchenUnit.grams
                        : KitchenUnit.milliliters) ??
                double.infinity) <=
            100,
      };

  KitchenItem copyWith({
    String? name,
    double? quantity,
    KitchenUnit? unit,
    StorageArea? area,
  }) =>
      KitchenItem(
        id: id,
        name: name ?? this.name,
        quantity: quantity ?? this.quantity,
        unit: unit ?? this.unit,
        area: area ?? this.area,
        foodRecordId: foodRecordId,
        brand: brand,
        foodType: foodType,
        preparationState: preparationState,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'quantity': quantity,
        'unit': unit.name,
        'area': area.name,
        'foodRecordId': foodRecordId,
        if (brand != null) 'brand': brand,
        if (foodType != null) 'foodType': foodType,
        if (preparationState != null) 'preparationState': preparationState,
      };

  factory KitchenItem.fromJson(Map<String, dynamic> json) => KitchenItem(
        id: json['id'] as String,
        name: json['name'] as String,
        quantity: (json['quantity'] as num).toDouble(),
        unit: KitchenUnit.values.byName(json['unit'] as String),
        area: StorageArea.values.byName(json['area'] as String),
        foodRecordId: json['foodRecordId'] as String?,
        brand: json['brand'] as String?,
        foodType: json['foodType'] as String?,
        preparationState: json['preparationState'] as String?,
      );
}
