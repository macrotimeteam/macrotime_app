import 'dart:convert';

import 'package:macro_time/features/profile/data/food_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LocalFoodRepository implements FoodRepository {
  static const String storageKey = 'macrotime_saved_foods';

  Future<Map<String, FoodRecord>> loadFoods() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(storageKey);

    if (saved == null || saved.isEmpty) {
      return {};
    }

    final List<dynamic> data = jsonDecode(saved);
    final Map<String, FoodRecord> foods = {};

    for (final item in data) {
      final food = FoodRecord.fromMap(
        Map<String, dynamic>.from(item as Map),
      );

      foods[food.id] = food;
    }

    return foods;
  }

  Future<void> storeFoods(Map<String, FoodRecord> foods) async {
    final prefs = await SharedPreferences.getInstance();

    final data = foods.values.map((food) => food.toMap()).toList();

    final saved = await prefs.setString(storageKey, jsonEncode(data));

    if (!saved) {
      throw Exception('Could not save foods on this device');
    }
  }

  @override
  Future<List<FoodRecord>> searchFoods(String search) async {
    final foods = await loadFoods();
    final query = search.trim().toLowerCase();

    return foods.values.where((food) {
      return food.name.toLowerCase().contains(query) ||
          (food.brand?.toLowerCase().contains(query) ?? false) ||
          (food.barcode?.contains(query) ?? false);
    }).toList();
  }

  @override
  Future<FoodRecord?> getFoodById(String id) async {
    final foods = await loadFoods();
    return foods[id];
  }

  @override
  Future<FoodRecord?> getFoodByBarcode(String barcode) async {
    final foods = await loadFoods();

    for (final food in foods.values) {
      if (food.barcode == barcode) {
        return food;
      }
    }

    return null;
  }

  @override
  Future<void> saveFood(FoodRecord food) async {
    final foods = await loadFoods();

    for (final existing in foods.values) {
      if (existing.barcode != null &&
          existing.barcode == food.barcode &&
          existing.id != food.id) {
        throw Exception('A food with this barcode already exists');
      }
    }

    foods[food.id] = food;

    await storeFoods(foods);
  }
}
