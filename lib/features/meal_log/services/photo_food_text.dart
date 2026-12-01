final _foodWord = RegExp(
  r'\b(?:matcha|tea|coffee|latte|americano|espresso|cappuccino|mocha|smoothie|boba|cocoa|'
  r'juice|lemonade|milk|yogurt|soda|water|shake|chocolate|ice cream|'
  r'chicken|turkey|beef|steak|pork|bacon|salmon|fish|tuna|shrimp|tofu|eggs?|'
  r'rice|pasta|noodles?|ramen|spaghetti|pizza|sandwich|burger|burrito|tacos?|'
  r'soup|salad|fries|potato(?:es)?|sushi|bread|toast|bagel|cheese|beans|lentils|'
  r'cereal|oats?|oatmeal|granola|muffin|cookie|waffles?|pancakes?|'
  r'apple|banana|orange|mango|pear|peach|plum|persimmons?|berries|strawberries|avocado|broccoli|'
  r'tomato|carrot|nuts?|pretzels?|crackers?|chips|popcorn)\b',
  caseSensitive: false,
);

final _receiptMetadata = RegExp(
  r'^(?:(?:order(?:\s+(?:name|number|no\.?))?|customer(?:\s+name)?|'
  r'cashier|ticket|pickup|table|lobby|dine[ -]?in|to[ -]?go|'
  r'subtotal|total|tax|tip|payment|receipt|date|time)\b|'
  r'\d{1,2}:\d{2}\b)',
  caseSensitive: false,
);

final _modifier = RegExp(
  r'^(?:no|without|extra|add|light|less|sub(?:stitute)?)\s+'
  r'(?:whip(?:ped cream)?|milk|cream|ice|sugar|syrup|cheese|salt|butter|'
  r'sauce|mayo|dressing|onions?|pickles?|tomato(?:es)?|foam|shots?)\b|'
  r'^(?:(?:almond|oat|soy|coconut|skim|whole|nonfat|dairy[ -]?free|'
  r'lactose[ -]?free|2%)\s+milk|whipped cream)$',
  caseSensitive: false,
);

String _normalizeFoodText(String text) => text
    .replaceAllMapped(
      RegExp(r'\b(?:hatcha|rnatcha|mat\s+cha)\b', caseSensitive: false),
      (_) => 'Matcha',
    )
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    // "American" at the end of an iced drink line is a truncated Americano.
    .replaceAll(
      RegExp(
        r'\b(?:iced|ived) (?:americano\b|american(?=$|,| (?:from|venti|grande|tall)\b))',
        caseSensitive: false,
      ),
      'Iced Americano',
    )
    .replaceFirst(
      RegExp(r'^v\s*-\s*(?=iced americano\b)', caseSensitive: false),
      'Venti ',
    );

/// Separates food identity and preparation details from order metadata.
class PhotoFoodText {
  PhotoFoodText(Iterable<String> lines)
      : lines = lines
            .map(_normalizeFoodText)
            .where(
                (line) => line.isNotEmpty && !_receiptMetadata.hasMatch(line))
            .take(24)
            .toList(growable: false);

  final List<String> lines;

  String? get itemLine {
    final namedItems = lines.where(_foodWord.hasMatch);
    return namedItems.where((line) => !_modifier.hasMatch(line)).firstOrNull ??
        namedItems
            .where((line) => !line.toLowerCase().startsWith('no '))
            .firstOrNull;
  }

  List<String> get modifiers => itemLine == null
      ? const []
      : lines
          .where((line) => line != itemLine && _modifier.hasMatch(line))
          .where((line) => line.length <= 55)
          .toSet()
          .take(5)
          .toList(growable: false);

  String? get searchName {
    final line = itemLine;
    if (line == null) return null;
    final terms =
        _foodWord.allMatches(line).map((match) => match[0]!.toLowerCase());
    // Printed abbreviations around a recognized food name are unreliable.
    return terms.toSet().take(4).join(' ');
  }

  String? get searchQuery {
    final name = searchName;
    if (name == null) return null;
    final milk = modifiers
        .where((line) =>
            line.toLowerCase().endsWith(' milk') &&
            !line.toLowerCase().startsWith('no ') &&
            !line.toLowerCase().startsWith('without '))
        .firstOrNull;
    return milk == null ? name : '$name ${milk.toLowerCase()}';
  }

  bool matchesName(String name) {
    final identity = searchName;
    if (identity == null) return true;
    final text = _normalizeFoodText(name).toLowerCase();
    return identity.split(' ').every(
        (word) => RegExp('\\b${RegExp.escape(word)}s?\\b').hasMatch(text));
  }

  bool contradictsMilk(String name) {
    final milk = modifiers.where(_milkChoice.hasMatch).firstOrNull;
    final claimed = _milkChoice.firstMatch(name);
    return milk != null &&
        claimed != null &&
        claimed[0]!.toLowerCase() != milk.toLowerCase();
  }

  String describeEstimate(String name) {
    final normalized = name.toLowerCase();
    final missing = modifiers
        .where((modifier) => !normalized.contains(modifier.toLowerCase()));
    return [name, ...missing].join(' · ');
  }
}

final _milkChoice = RegExp(
  r'\b(?:almond|oat|soy|coconut|skim|whole|nonfat|dairy[ -]?free|'
  r'lactose[ -]?free|2%)\s+milk\b',
  caseSensitive: false,
);

final _sceneObject = RegExp(
  r'\b(?:cup|mug|bottle|container|packaging)\b',
  caseSensitive: false,
);

String? photoFoodLabel(Iterable<String> labels) => labels
    .expand((label) => label.split(','))
    .map((label) => _normalizeFoodText(label.replaceAll('_', ' ')))
    .where(
        (label) => _foodWord.hasMatch(label) && !_sceneObject.hasMatch(label))
    .firstOrNull;

const _wholeFruitNames = {
  'apple',
  'banana',
  'orange',
  'mango',
  'pear',
  'peach',
  'plum',
  'persimmon',
  'avocado',
};

const _fruitQualifiers = {
  'a',
  'an',
  'one',
  '1',
  'raw',
  'fresh',
  'whole',
  'small',
  'medium',
  'large',
  'red',
  'green',
  'yellow',
  'gala',
  'fuji',
  'granny',
  'smith',
  'honeycrisp',
  'fuyu',
  'japanese',
  'fruit',
  'with',
  'skin',
};

/// A fruit token is only sufficient when the other words describe the fruit.
String? wholeFruitName(String value) {
  final words = RegExp(r'[a-z0-9]+')
      .allMatches(value.toLowerCase())
      .map((word) => word[0]!)
      .where((word) => !_fruitQualifiers.contains(word))
      .toList();
  return words.length == 1 && _wholeFruitNames.contains(words.single)
      ? words.single
      : null;
}
