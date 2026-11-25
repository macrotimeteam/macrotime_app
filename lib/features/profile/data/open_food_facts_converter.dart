import '../models/food_record.dart';

class OpenFoodFactsConverter {
  FoodRecord? convertProduct(Map<String, dynamic> product) {
    String barcode = (product['code'] ?? '').toString().trim();
    final englishName = (product['product_name_en'] ?? '').toString().trim();
    final name = englishName.isNotEmpty
        ? englishName
        : (product['product_name'] ?? '').toString().trim();
    final brands = product['brands'];
    final brand = brands is List
        ? brands
            .whereType<String>()
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .join(', ')
        : (brands ?? '').toString().trim();

    if (barcode.isEmpty || name.isEmpty) {
      return null;
    }

    Map<String, dynamic> nutrition = {};

    if (product['nutriments'] is Map) {
      nutrition = Map<String, dynamic>.from(product['nutriments']);
    }

    // Default to nutrition per 100 grams.
    double servingSize = 100;
    String servingUnit = 'g';

    double? quantity = readNumber(product['serving_quantity']);
    String quantityUnit =
        (product['serving_quantity_unit'] ?? '').toString().trim();

    // Use the reported serving size only when we can scale it safely.
    if (quantity != null &&
        quantity > 0 &&
        (quantityUnit == 'g' || quantityUnit == 'ml' || quantityUnit == 'mL')) {
      servingSize = quantity;
      servingUnit = quantityUnit == 'ml' ? 'mL' : quantityUnit;
    }

    double? calories = readNumber(nutrition['energy-kcal_100g']);
    double? protein = readNumber(nutrition['proteins_100g']);
    double? carbs = readNumber(nutrition['carbohydrates_100g']);
    double? fat = readNumber(nutrition['fat_100g']);

    double multiplier = servingSize / 100;

    calories = calories == null ? null : calories * multiplier;
    protein = protein == null ? null : protein * multiplier;
    carbs = carbs == null ? null : carbs * multiplier;
    fat = fat == null ? null : fat * multiplier;

    List<String> allergens = [];

    if (product['allergens_tags'] is List) {
      for (dynamic item in product['allergens_tags']) {
        String allergen = item.toString().replaceFirst('en:', '');
        if (allergen.isNotEmpty) {
          allergens.add(allergen);
        }
      }
    }

    String ingredientsText =
        (product['ingredients_text'] ?? '').toString().trim();

    List<String> ingredients = [];

    if (ingredientsText.isNotEmpty) {
      ingredients.add(ingredientsText);
    }

    return FoodRecord(
      id: 'off_$barcode',
      name: name,
      type: 'packaged',
      brand: brand.isEmpty ? null : brand,
      barcode: barcode,
      servingSize: servingSize,
      servingUnit: servingUnit,
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
      ingredients: ingredients,
      allergens: allergens,
      source: 'open_food_facts',
      verificationStatus: 'unverified',
    );
  }

  double? readNumber(dynamic value) {
    final number = value is num
        ? value.toDouble()
        : value is String
            ? double.tryParse(value)
            : null;
    return number != null && number.isFinite && number >= 0 ? number : null;
  }
}
