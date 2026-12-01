/// Defines the supported serving units for Meal Log entries.
/// Users can select the appropriate unit when logging food.
enum ServingUnit {
  grams, // Weight measured in grams.
  ounces, // Weight measured in ounces.
  pounds, // Weight measured in pounds.
  cups, // Volume measured in cups.
  count, // Individual items, such as eggs or bananas.
}

/// Provides user-friendly labels for each serving unit.
extension ServingUnitLabel on ServingUnit {
  double? get gramsPerUnit => switch (this) {
        ServingUnit.grams => 1,
        ServingUnit.ounces => 28.349523125,
        ServingUnit.pounds => 453.59237,
        _ => null,
      };

  static (ServingUnit, double)? parseLabel(String label) {
    final match =
        RegExp(r'^([\d.]+(?:e[+-]?\d+)?)\s*([a-z]+)$', caseSensitive: false)
            .firstMatch(label.trim());
    if (match == null) return null;
    final amount = double.tryParse(match[1]!);
    if (amount == null || !amount.isFinite || amount <= 0) return null;
    final unit = switch (match[2]!.toLowerCase()) {
      'g' || 'gram' || 'grams' => ServingUnit.grams,
      'oz' || 'ounce' || 'ounces' => ServingUnit.ounces,
      'lb' || 'lbs' || 'pound' || 'pounds' => ServingUnit.pounds,
      'cup' || 'cups' => ServingUnit.cups,
      'item' || 'items' || 'count' => ServingUnit.count,
      _ => null,
    };
    return unit == null ? null : (unit, amount);
  }

  /// Displays the full unit name in the Meal Log interface.
  String get label => switch (this) {
        ServingUnit.grams => 'Grams (g)',
        ServingUnit.ounces => 'Ounces (oz)',
        ServingUnit.pounds => 'Pounds (lb)',
        ServingUnit.cups => 'Cups',
        ServingUnit.count => 'Items',
      };

  /// Provides shorter unit names for meal summaries.
  String get abbreviation => switch (this) {
        ServingUnit.grams => 'g',
        ServingUnit.ounces => 'oz',
        ServingUnit.pounds => 'lb',
        ServingUnit.cups => 'cups',
        ServingUnit.count => 'items',
      };
}
