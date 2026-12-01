import 'package:macro_time/features/profile/models/food_record.dart';

final _nonWord = RegExp(r'[^a-z0-9]+');

String normalizedFoodName(String value) =>
    value.toLowerCase().replaceAll(_nonWord, ' ').trim();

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

final _normalizedNames = Expando<String>('normalized food name');

RegExp _phrasePattern(String phrase) =>
    RegExp('(?:^| )${RegExp.escape(phrase)}' r'([a-z0-9]*)(?= |$)');

bool matchesFoodName(String query, String name) {
  final phrase = normalizedFoodName(query);
  return phrase.isNotEmpty &&
      _phrasePattern(phrase).hasMatch(normalizedFoodName(name));
}

/// Completed words match at word boundaries. The last word can be a prefix.
List<FoodRecord> rankFoodSearch(
  String query,
  Iterable<FoodRecord> foods,
  Map<String, int> popularity, {
  Set<String> recommended = const {},
  List<FoodRecord> additional = const [],
}) {
  final phrase = normalizedFoodName(query);
  if (phrase.isEmpty) return [];
  final pattern = _phrasePattern(phrase);
  final ranked = <({
    FoodRecord food,
    String name,
    int tier,
    int source,
    int order,
    int catalogPriority,
    String completion
  })>[];
  final primaryCount = foods.length;
  var index = 0;
  for (final food in foods.followedBy(additional)) {
    final isAdditional = index++ >= primaryCount;
    final name = _normalizedNames[food] ??= normalizedFoodName(food.name);
    if (!name.contains(phrase)) continue;
    final match = pattern.firstMatch(name);
    if (match == null) continue;
    final remainder =
        (name.substring(0, match.start) + ' ' + name.substring(match.end))
            .trim();
    final completion = match[1]!;
    final tier = switch (remainder) {
      '' => completion.isEmpty ? 0 : 1,
      _ when remainder.split(' ').every(_simpleQualifiers.contains) => 1,
      _ => 2,
    };
    final source = isAdditional
        ? 3
        : switch (food.source) {
            'usda_food_data_central' => 0,
            'open_food_facts' => 1,
            _ => 2,
          };
    ranked.add((
      food: food,
      name: name,
      tier: tier,
      source: source,
      catalogPriority:
          recommended.contains(food.id) && (tier < 2 || completion.isNotEmpty)
              ? tier
              : 3,
      completion: completion == 's' ? '' : completion,
      order: ranked.length,
    ));
  }
  ranked.sort((a, b) {
    // Keep a familiar catalog completion ahead of a product whose upstream
    // name happens to end exactly at the half-typed word.
    final byCatalogMatch = a.catalogPriority.compareTo(b.catalogPriority);
    if (byCatalogMatch != 0) return byCatalogMatch;
    final byTier = a.tier.compareTo(b.tier);
    if (byTier != 0) return byTier;
    final bySource = a.source.compareTo(b.source);
    if (bySource != 0) return bySource;
    final byRecommendation = (recommended.contains(b.food.id) ? 1 : 0)
        .compareTo(recommended.contains(a.food.id) ? 1 : 0);
    if (byRecommendation != 0) return byRecommendation;
    final byPopularity =
        (popularity[b.food.id] ?? 0).compareTo(popularity[a.food.id] ?? 0);
    if (byPopularity != 0) return byPopularity;
    return a.order.compareTo(b.order);
  });

  final names = <String>{};
  final barcodes = <String>{};
  final results = <FoodRecord>[];
  final simpleCounts = <String, int>{};
  for (final result in ranked) {
    final simple = simpleCounts[result.completion] ?? 0;
    if (result.tier < 2 && simple >= 5) continue;
    if (names.contains(result.name) ||
        (result.food.barcode != null &&
            barcodes.contains(result.food.barcode))) {
      continue;
    }
    names.add(result.name);
    if (result.food.barcode case final barcode?) barcodes.add(barcode);
    if (result.tier < 2) simpleCounts[result.completion] = simple + 1;
    results.add(result.food);
    if (results.length == 20) break;
  }
  return results;
}
