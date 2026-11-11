import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';

/// Conservative ingredient → inventory matching.
///
/// A wrong match silently consumes the wrong food and corrupts macros, so the
/// matcher prefers "unresolved" over guessing:
/// * Same FoodRecord ID → exact. Different FoodRecord IDs → never the same food.
/// * Same identifying words and same preparation state → high.
/// * One name contained in the other, or a state only one side states → low
///   (reported as a candidate, never counted as available).
/// * Units only combine within one dimension (mass/volume/count).
class KitchenMatcher {
  const KitchenMatcher();

  /// Preparation/processing states that change nutrition. Two different
  /// stated states never match ("cooked rice" is not dry "rice").
  static const _states = <List<String>>[
    ['raw', 'uncooked'],
    ['cooked', 'roasted', 'grilled', 'baked', 'boiled', 'steamed'],
    ['breaded', 'battered', 'crispy', 'nugget'],
    ['fried'],
    ['dried', 'dehydrated'],
    ['canned', 'tinned'],
    ['smoked', 'cured'],
    ['powder', 'powdered'],
  ];

  /// Words that never identify a food. Nutritionally meaningful words such as
  /// boneless/skinless are deliberately NOT here.
  static const _noise = {
    'organic',
    'premium',
    'natural',
    'brand',
    'value',
    'select',
    'grade',
    'pack',
    'family',
    'size',
    'large',
    'medium',
    'small',
    'frozen',
    'the',
    'and',
    'of',
    'with',
    'an',
  };

  KitchenMatch match(
    IngredientRequirement requirement,
    Iterable<KitchenItem> inventory,
  ) {
    final wanted = tokens(requirement.name);
    final wantedState = stateOf(requirement.name);
    final resolved = <(KitchenItem, MatchConfidence)>[];
    final candidates = <KitchenItem>[];

    for (final item in inventory) {
      final confidence = _confidence(requirement, wanted, wantedState, item);
      if (confidence.isResolved) {
        resolved.add((item, confidence));
      } else if (confidence == MatchConfidence.low) {
        candidates.add(item);
      }
    }

    final best = resolved.any((r) => r.$2 == MatchConfidence.exact)
        ? MatchConfidence.exact
        : resolved.isNotEmpty
            ? MatchConfidence.high
            : candidates.isNotEmpty
                ? MatchConfidence.low
                : MatchConfidence.none;
    final items = [for (final r in resolved) r.$1];

    if (items.isEmpty) {
      return KitchenMatch(
        requirement: requirement,
        confidence: best,
        status:
            candidates.isEmpty ? MatchStatus.missing : MatchStatus.unresolved,
        candidates: candidates,
        availableAmount: candidates.isEmpty && requirement.hasAmount ? 0 : null,
        note: candidates.isEmpty
            ? null
            : 'Similar foods found. Confirm before using them.',
      );
    }

    final unit = requirement.unit;
    final needed = requirement.amount;
    if (unit == null || needed == null) {
      return KitchenMatch(
        requirement: requirement,
        confidence: best,
        status: MatchStatus.available,
        matchedItems: items,
        candidates: candidates,
      );
    }

    final comparable = items.where((i) => i.unit.canConvertTo(unit)).toList();
    if (comparable.isEmpty) {
      return KitchenMatch(
        requirement: requirement,
        confidence: best,
        status: MatchStatus.unresolved,
        matchedItems: items,
        candidates: candidates,
        note: 'Kitchen amount uses a different kind of unit. '
            'Check before buying or cooking.',
      );
    }
    final available = roundQuantity(comparable.fold<double>(
        0, (sum, item) => sum + item.unit.convert(item.quantity, unit)!));
    final enough = available + 0.0005 >= needed;
    final skipped = items.length - comparable.length;
    return KitchenMatch(
      requirement: requirement,
      confidence: best,
      status: enough ? MatchStatus.available : MatchStatus.partial,
      matchedItems: comparable,
      candidates: candidates,
      availableAmount: available,
      note: skipped > 0
          ? '$skipped matching item(s) use a different unit and were not counted.'
          : null,
    );
  }

  List<KitchenMatch> matchAll(
    Iterable<IngredientRequirement> requirements,
    Iterable<KitchenItem> inventory,
  ) {
    final items = inventory.toList();
    return [for (final r in requirements) match(r, items)];
  }

  MatchConfidence _confidence(
    IngredientRequirement requirement,
    Set<String> wanted,
    int? wantedState,
    KitchenItem item,
  ) {
    final wantedId = requirement.foodRecordId;
    final itemId = item.foodRecordId;
    if (wantedId != null && itemId != null) {
      return wantedId == itemId ? MatchConfidence.exact : MatchConfidence.none;
    }
    final have = tokens(item.name);
    if (wanted.isEmpty || have.isEmpty) return MatchConfidence.none;
    final itemState = stateOf(item.name);
    if (wantedState != null && itemState != null && wantedState != itemState) {
      return MatchConfidence.none;
    }
    final sameWords =
        wanted.length == have.length && wanted.every(have.contains);
    if (sameWords && wantedState == itemState) return MatchConfidence.high;
    if (sameWords ||
        wanted.every(have.contains) ||
        have.every(wanted.contains)) {
      return MatchConfidence.low;
    }
    return MatchConfidence.none;
  }

  /// Normalized identifying words: lowercase, singular, no noise or states.
  static Set<String> tokens(String value) => _words(value)
      .where((word) => !_noise.contains(word))
      .where((word) => !_states.any((group) => group.contains(word)))
      .toSet();

  /// Index of the preparation state named in [value], or null when unstated.
  static int? stateOf(String value) {
    final words = _words(value).toSet();
    for (var index = 0; index < _states.length; index++) {
      if (_states[index].any(words.contains)) return index;
    }
    return null;
  }

  /// Same identity key the Grocery list uses to merge duplicates.
  static String identityKey(String name) {
    final sorted = tokens(name).toList()..sort();
    final state = stateOf(name);
    return '${sorted.join(' ')}${state == null ? '' : '#$state'}';
  }

  static Iterable<String> _words(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .split(RegExp(r'\s+'))
      .where((word) => word.length > 1)
      .map(_singular);

  static String _singular(String word) {
    if (word.length > 4 && word.endsWith('ies')) {
      return '${word.substring(0, word.length - 3)}y';
    }
    for (final ending in ['oes', 'ches', 'shes', 'xes', 'sses']) {
      if (word.length > ending.length + 1 && word.endsWith(ending)) {
        return word.substring(0, word.length - 2);
      }
    }
    if (word.length > 3 && word.endsWith('s') && !word.endsWith('ss')) {
      return word.substring(0, word.length - 1);
    }
    return word;
  }
}
