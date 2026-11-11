import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/services/kitchen_matcher.dart';

/// What still has to be bought for one requirement.
class GroceryDeficit {
  const GroceryDeficit({
    required this.requirement,
    required this.status,
    required this.available,
    required this.deficit,
    this.note,
  });

  final IngredientRequirement requirement;
  final MatchStatus status;

  /// Inventory that can be used for this requirement, in its unit. Null when
  /// the Kitchen amount cannot be compared (unresolved).
  final double? available;

  /// Amount to buy, in the requirement's unit.
  final double deficit;
  final String? note;

  String get name => requirement.name;
  KitchenUnit get unit => requirement.unit!;

  /// Unresolved rows are still worth listing, but the user should check first.
  bool get needsReview => status == MatchStatus.unresolved;
}

/// Pure recipe/plan deficit calculation: required amount minus available.
///
/// * Requirements for the same food and unit dimension are combined first.
/// * Inventory used by one requirement is not available to the next one.
/// * Unresolved matches never subtract inventory; the full amount is listed
///   with a review note instead.
class DeficitCalculator {
  const DeficitCalculator([this._matcher = const KitchenMatcher()]);
  final KitchenMatcher _matcher;

  List<GroceryDeficit> calculate(
    Iterable<IngredientRequirement> requirements,
    Iterable<KitchenItem> inventory,
  ) {
    final combined = _combine(requirements);
    // Remaining quantity per Kitchen item, in that item's own unit.
    final remaining = {for (final item in inventory) item.id: item};
    final result = <GroceryDeficit>[];

    for (final requirement in combined) {
      final match = _matcher.match(requirement, remaining.values);
      final needed = requirement.amount!;
      switch (match.status) {
        case MatchStatus.available:
        case MatchStatus.partial:
          var still = needed;
          for (final item in match.matchedItems) {
            if (still <= 0) break;
            final have = item.unit.convert(item.quantity, requirement.unit!)!;
            final take = have < still ? have : still;
            still = roundQuantity(still - take);
            final left = roundQuantity(
                item.quantity - requirement.unit!.convert(take, item.unit)!);
            if (left <= 0 ||
                (item.unit == KitchenUnit.count &&
                    left != left.roundToDouble())) {
              remaining.remove(item.id);
            } else {
              remaining[item.id] = item.copyWith(quantity: left);
            }
          }
          if (still > 0) {
            result.add(GroceryDeficit(
              requirement: requirement,
              status: MatchStatus.partial,
              available: roundQuantity(needed - still),
              deficit: still,
              note: 'Some of this is already in your Kitchen.',
            ));
          }
        case MatchStatus.missing:
          result.add(GroceryDeficit(
            requirement: requirement,
            status: MatchStatus.missing,
            available: 0,
            deficit: needed,
          ));
        case MatchStatus.unresolved:
          result.add(GroceryDeficit(
            requirement: requirement,
            status: MatchStatus.unresolved,
            available: null,
            deficit: needed,
            note: match.note ?? 'Check your Kitchen before buying.',
          ));
      }
    }
    return result;
  }

  /// Merges duplicate requirements (same food identity and unit dimension),
  /// keeping the first requirement's unit.
  List<IngredientRequirement> _combine(
      Iterable<IngredientRequirement> requirements) {
    final byKey = <String, IngredientRequirement>{};
    for (final requirement in requirements) {
      if (!requirement.hasAmount) {
        throw ArgumentError(
            'Deficits need an amount and unit for ${requirement.name}.');
      }
      final key =
          '${requirement.foodRecordId ?? KitchenMatcher.identityKey(requirement.name)}'
          '|${requirement.unit!.dimension.name}';
      final existing = byKey[key];
      if (existing == null) {
        byKey[key] = requirement;
        continue;
      }
      byKey[key] = IngredientRequirement(
        name: existing.name,
        amount: roundQuantity(existing.amount! +
            requirement.unit!.convert(requirement.amount!, existing.unit!)!),
        unit: existing.unit,
        foodRecordId: existing.foodRecordId ?? requirement.foodRecordId,
      );
    }
    return byKey.values.toList();
  }
}
