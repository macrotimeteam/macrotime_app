import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';

/// Conservative ingredient → inventory matching.
///
/// A wrong match silently consumes the wrong food and corrupts macros, so the
/// matcher prefers "unresolved" over guessing:
/// * A requirement pinned to a Kitchen item ID (the AI Coach's
///   `kitchenItemId`) → exact, for that item only.
/// * Same FoodRecord ID → exact. Different FoodRecord IDs → never the same food.
/// * Same identifying words and same preparation state → high. Brand words of
///   a linked packaged product are not identifying, so a generic "Greek
///   yogurt" can be met by a linked "Chobani Greek Yogurt".
/// * When a specific brand is requested, any other (or unknown) brand is only
///   a candidate.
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
  static const _cookedState = 1;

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
    final pinnedId = requirement.kitchenItemId;
    if (pinnedId != null) {
      for (final item in inventory) {
        if (item.id == pinnedId) {
          return _resolve(requirement, [item], MatchConfidence.exact, const []);
        }
      }
      // The chosen item is gone (used up or removed): match by identity.
    }

    final resolved = <(KitchenItem, MatchConfidence)>[];
    final candidates = <KitchenItem>[];
    for (final item in inventory) {
      final confidence = confidenceFor(requirement, item);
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
    return _resolve(
        requirement, [for (final r in resolved) r.$1], best, candidates);
  }

  KitchenMatch _resolve(
    IngredientRequirement requirement,
    List<KitchenItem> items,
    MatchConfidence best,
    List<KitchenItem> candidates,
  ) {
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

  /// How confidently [item] is the food [requirement] asks for.
  MatchConfidence confidenceFor(
    IngredientRequirement requirement,
    KitchenItem item,
  ) {
    final wantedId = requirement.foodRecordId;
    final itemId = item.foodRecordId;
    if (wantedId != null && itemId != null) {
      return wantedId == itemId ? MatchConfidence.exact : MatchConfidence.none;
    }
    final wanted = tokens(requirement.name, brand: requirement.brand);
    final have = tokens(item.name, brand: item.brand);
    if (wanted.isEmpty || have.isEmpty) return MatchConfidence.none;
    final wantedState = stateOf(requirement.name);
    final itemState = itemStateOf(item);
    if (wantedState != null && itemState != null && wantedState != itemState) {
      return MatchConfidence.none;
    }
    final sameWords =
        wanted.length == have.length && wanted.every(have.contains);
    final wantedBrand = requirement.brand;
    final brandConfirmed =
        wantedBrand == null || _sameBrand(wantedBrand, item.brand);
    if (sameWords && wantedState == itemState && brandConfirmed) {
      return MatchConfidence.high;
    }
    if (sameWords ||
        wanted.every(have.contains) ||
        have.every(wanted.contains)) {
      return MatchConfidence.low;
    }
    return MatchConfidence.none;
  }

  /// Preparation state stated in an item's name, or recorded on its linked
  /// FoodRecord. A recorded "raw" is the default form of an ingredient, so it
  /// only counts when the name says so.
  static int? itemStateOf(KitchenItem item) =>
      stateOf(item.name) ??
      (item.preparationState == 'cooked' ? _cookedState : null);

  static bool _sameBrand(String wanted, String? have) =>
      have != null && _words(wanted).join(' ') == _words(have).join(' ');

  /// Normalized identifying words: lowercase, singular, no noise or states.
  /// Words of [brand] are removed too, so a linked packaged product is
  /// identified by what it is rather than who made it.
  static Set<String> tokens(String value, {String? brand}) {
    final brandWords = brand == null ? const <String>{} : _words(brand).toSet();
    return _words(value)
        .where((word) => !_noise.contains(word))
        .where((word) => !brandWords.contains(word))
        .where((word) => !_states.any((group) => group.contains(word)))
        .toSet();
  }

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
