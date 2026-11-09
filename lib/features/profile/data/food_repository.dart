import '../models/food_record.dart';

abstract class FoodRepository {
  Future<List<FoodRecord>> searchFoods(String search);

  Future<FoodRecord?> getFoodById(String id);

  Future<FoodRecord?> getFoodByBarcode(String barcode);

  Future<void> saveFood(FoodRecord food);
}
