/// Defines the supported serving units for Meal Log entries.
/// Users can select the appropriate unit when logging food.
enum ServingUnit {
  grams,   // Weight measured in grams.
  ounces,  // Weight measured in ounces.
  cups,    // Volume measured in cups.
  count,   // Individual items, such as eggs or bananas.
}

/// Provides user-friendly labels for each serving unit.
extension ServingUnitLabel on ServingUnit {

  /// Displays the full unit name in the Meal Log interface.
  String get label => switch (this) {
        ServingUnit.grams => 'Grams (g)',
        ServingUnit.ounces => 'Ounces (oz)',
        ServingUnit.cups => 'Cups',
        ServingUnit.count => 'Count',
      };

  /// Provides shorter unit names for meal summaries.
  String get abbreviation => switch (this) {
        ServingUnit.grams => 'g',
        ServingUnit.ounces => 'oz',
        ServingUnit.cups => 'cups',
        ServingUnit.count => 'items',
      };
}
