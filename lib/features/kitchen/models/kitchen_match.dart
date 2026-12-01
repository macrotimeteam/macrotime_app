import 'package:macro_time/features/kitchen/models/kitchen_item.dart';

/// One ingredient or product another feature (AI planning, recipes, Grocery)
/// wants to know about. [amount]/[unit] are optional: without them the match
/// only answers "is it in the Kitchen?".
class IngredientRequirement {
  IngredientRequirement({
    required String name,
    this.amount,
    this.unit,
    this.foodRecordId,
    String? brand,
    this.kitchenItemId,
  })  : name = name.trim(),
        brand = brand == null || brand.trim().isEmpty ? null : brand.trim() {
    if (this.name.isEmpty) {
      throw ArgumentError('An ingredient needs a name.');
    }
    if ((amount == null) != (unit == null)) {
      throw ArgumentError('Amount and unit must be given together.');
    }
    final value = amount;
    if (value != null && (!value.isFinite || value <= 0)) {
      throw ArgumentError('Ingredient amount must be positive.');
    }
  }

  final String name;
  final double? amount;
  final KitchenUnit? unit;

  /// Julian's canonical FoodRecord ID when the caller knows it.
  final String? foodRecordId;

  /// Brand when a specific packaged product is wanted. Null means any brand
  /// (a generic ingredient).
  final String? brand;

  /// A specific Kitchen item the caller already chose, e.g. the
  /// `kitchenItemId` the AI Coach puts on Kitchen-mode ingredients.
  final String? kitchenItemId;

  bool get hasAmount => amount != null;
}

/// How sure the matcher is that an inventory item is the requested food.
enum MatchConfidence {
  /// Same FoodRecord ID on both sides.
  exact,

  /// Same normalized name and compatible preparation state.
  high,

  /// Plausible but uncertain (e.g. "milk" vs "chocolate milk"). Never counted
  /// as available; surfaced so the user can confirm.
  low,

  /// Nothing similar in the Kitchen.
  none;

  bool get isResolved => this == exact || this == high;
}

enum MatchStatus {
  /// Resolved and, when an amount was requested, enough is on hand.
  available,

  /// Resolved but less than the requested amount is on hand.
  partial,

  /// Nothing resolved in the Kitchen.
  missing,

  /// Only uncertain candidates exist, or the units cannot be compared.
  /// Callers must ask the user instead of consuming inventory.
  unresolved,
}

/// Result of asking the Kitchen about one [IngredientRequirement].
class KitchenMatch {
  KitchenMatch({
    required this.requirement,
    required this.confidence,
    required this.status,
    Iterable<KitchenItem> matchedItems = const [],
    Iterable<KitchenItem> candidates = const [],
    this.availableAmount,
    this.note,
  })  : matchedItems = List.unmodifiable(matchedItems),
        candidates = List.unmodifiable(candidates);

  final IngredientRequirement requirement;
  final MatchConfidence confidence;
  final MatchStatus status;

  /// Inventory items confidently identified as the requested food.
  final List<KitchenItem> matchedItems;

  /// Uncertain items a person should confirm. Never consumed automatically.
  final List<KitchenItem> candidates;

  /// Total on hand in the requirement's unit, when it can be compared.
  final double? availableAmount;

  /// Short human-readable explanation for unresolved/partial results.
  final String? note;

  bool get isAvailable => status == MatchStatus.available;

  /// Amount still needed in the requirement's unit (null without an amount or
  /// when the Kitchen amount cannot be compared).
  double? get deficit {
    final needed = requirement.amount;
    if (needed == null) return null;
    if (status == MatchStatus.missing) return needed;
    final have = availableAmount;
    if (have == null) return null;
    final short = roundQuantity(needed - have);
    return short > 0 ? short : 0;
  }
}
