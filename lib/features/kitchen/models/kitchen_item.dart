enum StorageArea {
  pantry('Pantry'),
  fridge('Fridge'),
  freezer('Freezer'),
  other('Other');

  const StorageArea(this.label);
  final String label;
}

enum KitchenUnit {
  count('count'),
  grams('g'),
  kilograms('kg'),
  ounces('oz'),
  pounds('lb'),
  milliliters('mL'),
  liters('L');

  const KitchenUnit(this.label);
  final String label;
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
  }) : name = name.trim() {
    if (id.isEmpty ||
        this.name.isEmpty ||
        !quantity.isFinite ||
        quantity <= 0) {
      throw ArgumentError('An item needs an ID, name and positive quantity.');
    }
    if (unit == KitchenUnit.count && quantity != quantity.roundToDouble()) {
      throw ArgumentError('Count must be a whole number.');
    }
  }

  final String id;
  final String name;
  final double quantity;
  final KitchenUnit unit;
  final StorageArea area;

  /// Canonical identity supplied by Food Database when available.
  final String? foodRecordId;

  String get quantityLabel =>
      '${quantity == quantity.roundToDouble() ? quantity.toInt() : quantity} ${unit.label}';

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'quantity': quantity,
        'unit': unit.name,
        'area': area.name,
        'foodRecordId': foodRecordId,
      };

  factory KitchenItem.fromJson(Map<String, dynamic> json) => KitchenItem(
        id: json['id'] as String,
        name: json['name'] as String,
        quantity: (json['quantity'] as num).toDouble(),
        unit: KitchenUnit.values.byName(json['unit'] as String),
        area: StorageArea.values.byName(json['area'] as String),
        foodRecordId: json['foodRecordId'] as String?,
      );
}
