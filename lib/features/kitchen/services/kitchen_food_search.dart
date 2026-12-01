import 'package:macro_time/features/meal_log/services/food_search_ranking.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';
import 'package:macro_time/features/profile/data/food_repository.dart';
import 'package:macro_time/features/profile/data/local_food_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

/// Finds Food Database records a Kitchen item can be linked to.
typedef KitchenFoodSearch = Future<List<FoodRecord>> Function(String query);

/// Searches the user's saved foods (including scanned packaged products) and
/// the bundled USDA catalog, ranked by the same rules as Meal Log search.
/// Kitchen only stores the chosen record's ID and identity hints; it never
/// creates or edits food records.
Future<List<FoodRecord>> searchFoodDatabase(
  String query, {
  FoodRepository? savedFoods,
  int limit = 12,
}) async {
  final trimmed = query.trim();
  if (trimmed.length < 2) return const [];
  var saved = const <FoodRecord>[];
  try {
    saved = await (savedFoods ?? LocalFoodRepository()).searchFoods(trimmed);
  } catch (_) {
    // The catalog still works when saved foods cannot be read.
  }
  FoodDataCentral? catalog;
  var additional = const <FoodRecord>[];
  try {
    catalog = await FoodDataCentral.load();
    additional = await FoodDataCentral.loadSearchFoods();
  } catch (_) {
    // Saved foods still work when the bundled catalog cannot load.
  }
  return rankFoodSearch(
    trimmed,
    [...saved, ...?catalog?.foods],
    const {},
    recommended: catalog?.recommendedIds ?? const {},
    additional: additional,
  ).take(limit).toList();
}
