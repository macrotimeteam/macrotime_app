import 'package:macro_time/features/profile/models/food_record.dart';

String normalizedFoodName(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

const _simpleQualifiers = {
  'raw',
  'cooked',
  'roasted',
  'grilled',
  'baked',
  'fried',
  'stewed',
  'boiled',
  'boneless',
  'skinless',
  'skin',
  'on',
  'off',
  'meat',
  'only',
  'plain',
  'fresh',
  'frozen',
  'whole',
  'sliced',
  'diced',
  'strips',
  'tenders',
  'fillet',
  'fillets',
  'chopped',
  'organic',
  'natural',
  'smoked',
};

/// Restricts results to the complete phrase and groups preparation variants
/// ahead of combined meals.
List<FoodRecord> rankFoodSearch(
  String query,
  Iterable<FoodRecord> foods,
  Map<String, int> popularity,
) {
  final phrase = normalizedFoodName(query);
  if (phrase.isEmpty) return [];
  final needle = ' $phrase ';
  final ranked =
      <({FoodRecord food, String name, int tier, int source, int order})>[];
  for (final food in foods) {
    final name = normalizedFoodName(food.name);
    final padded = ' $name ';
    if (!padded.contains(needle)) continue;
    final remainder = padded.replaceFirst(needle, ' ').trim();
    final tier = switch (remainder) {
      '' => 0,
      _ when remainder.split(' ').every(_simpleQualifiers.contains) => 1,
      _ => 2,
    };
    final source = switch (food.source) {
      'usda_food_data_central' => 0,
      'open_food_facts' => 1,
      _ => 2,
    };
    ranked.add((
      food: food,
      name: name,
      tier: tier,
      source: source,
      order: ranked.length
    ));
  }
  ranked.sort((a, b) {
    final byTier = a.tier.compareTo(b.tier);
    if (byTier != 0) return byTier;
    final bySource = a.source.compareTo(b.source);
    if (bySource != 0) return bySource;
    final byPopularity =
        (popularity[b.food.id] ?? 0).compareTo(popularity[a.food.id] ?? 0);
    if (byPopularity != 0) return byPopularity;
    return a.order.compareTo(b.order);
  });

  final names = <String>{};
  final barcodes = <String>{};
  final results = <FoodRecord>[];
  var simple = 0;
  for (final result in ranked) {
    if (result.tier < 2 && simple >= 5) continue;
    if (names.contains(result.name) ||
        (result.food.barcode != null &&
            barcodes.contains(result.food.barcode))) {
      continue;
    }
    names.add(result.name);
    if (result.food.barcode case final barcode?) barcodes.add(barcode);
    if (result.tier < 2) simple++;
    results.add(result.food);
    if (results.length == 20) break;
  }
  return results;
}
