import '../models/food_record.dart';
import 'food_repository.dart';

class InMemoryFoodRepository implements FoodRepository {
  final Map<String, FoodRecord> foods = {};

  @override
  Future<List<FoodRecord>> searchFoods(String search) async {
    List<FoodRecord> results = [];
    String text = search.trim().toLowerCase();

    for (FoodRecord food in foods.values) {
      String name = food.name.toLowerCase();
      String brand = (food.brand ?? '').toLowerCase();
      String barcode = food.barcode ?? '';

      if (name.contains(text) ||
          brand.contains(text) ||
          barcode.contains(text)) {
        results.add(food);
      }
    }

    return results;
  }

  @override
  Future<FoodRecord?> getFoodById(String id) async {
    return foods[id];
  }

  @override
  Future<FoodRecord?> getFoodByBarcode(String barcode) async {
    for (FoodRecord food in foods.values) {
      if (food.barcode != null && food.barcode == barcode) {
        return food;
      }
    }

    return null;
  }

  @override
  Future<void> saveFood(FoodRecord food) async {
    if (food.barcode != null) {
      FoodRecord? existingFood = await getFoodByBarcode(food.barcode!);

      if (existingFood != null && existingFood.id != food.id) {
        throw ArgumentError('Barcode already belongs to another food');
      }
    }

    foods[food.id] = food;
  }
}
