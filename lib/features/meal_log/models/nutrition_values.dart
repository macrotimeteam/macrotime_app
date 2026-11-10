/// Complete nutrition values: calories in kcal and macronutrients in grams.
///
/// Unknown values must be resolved before creating this model, not filled with
/// zero. Zero is valid only when the nutrient is known to be absent.
class NutritionValues {
  NutritionValues({
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
  }) {
    for (final field in <String, double>{
      'calories': calories,
      'protein': protein,
      'carbs': carbs,
      'fat': fat,
    }.entries) {
      if (!field.value.isFinite || field.value < 0) {
        throw ArgumentError.value(
            field.value, field.key, 'Must be finite and nonnegative');
      }
    }
  }

  final double calories;
  final double protein;
  final double carbs;
  final double fat;
}
