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

/// Part of one Kitchen item set aside for a requirement, in the item's unit.
class KitchenUse {
  const KitchenUse(this.item, this.amount);
  final KitchenItem item;
  final double amount;

  String get label => '${formatQuantity(amount, item.unit)} ${item.name}';
}

/// How one (combined) requirement is covered by the Kitchen.
class KitchenAllocation {
  KitchenAllocation({
    required this.requirement,
    required this.match,
    required Iterable<KitchenUse> uses,
    required this.shortfall,
  }) : uses = List.unmodifiable(uses);

  final IngredientRequirement requirement;
  final KitchenMatch match;

  /// Inventory confidently assigned to this requirement. Empty for
  /// missing/unresolved matches: uncertain food is never assigned.
  final List<KitchenUse> uses;

  /// Amount not covered, in the requirement's unit.
  final double shortfall;

  bool get needsReview => match.status == MatchStatus.unresolved;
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
  ) =>
      [
        for (final allocation in allocate(requirements, inventory))
          if (allocation.shortfall > 0)
            GroceryDeficit(
              requirement: allocation.requirement,
              status: switch (allocation.match.status) {
                MatchStatus.unresolved => MatchStatus.unresolved,
                MatchStatus.missing => MatchStatus.missing,
                _ => MatchStatus.partial,
              },
              available: switch (allocation.match.status) {
                MatchStatus.unresolved => null,
                MatchStatus.missing => 0.0,
                _ => roundQuantity(
                    allocation.requirement.amount! - allocation.shortfall),
              },
              deficit: allocation.shortfall,
              note: switch (allocation.match.status) {
                MatchStatus.unresolved =>
                  allocation.match.note ?? 'Check your Kitchen before buying.',
                MatchStatus.missing => null,
                _ => 'Some of this is already in your Kitchen.',
              },
            ),
      ];

  /// Assigns inventory to each (combined) requirement in order, so food used
  /// by one requirement is not counted again for the next.
  List<KitchenAllocation> allocate(
    Iterable<IngredientRequirement> requirements,
    Iterable<KitchenItem> inventory,
  ) {
    final combined = _combine(requirements);
    // Remaining quantity per Kitchen item, in that item's own unit.
    final remaining = {for (final item in inventory) item.id: item};
    final result = <KitchenAllocation>[];

    for (final requirement in combined) {
      final match = _matcher.match(requirement, remaining.values);
      final needed = requirement.amount!;
      final unit = requirement.unit!;
      if (match.status != MatchStatus.available &&
          match.status != MatchStatus.partial) {
        result.add(KitchenAllocation(
            requirement: requirement,
            match: match,
            uses: const [],
            shortfall: needed));
        continue;
      }
      final uses = <KitchenUse>[];
      var still = needed;
      for (final item in match.matchedItems) {
        if (still <= 0) break;
        final have = item.quantity;
        var take = unit.convert(still, item.unit)!;
        // Count is used in whole pieces (1.5 eggs means using 2).
        if (item.unit == KitchenUnit.count) take = take.ceilToDouble();
        if (take > have) take = have;
        if (take <= 0) continue;
        uses.add(KitchenUse(item, roundQuantity(take)));
        still = roundQuantity(still - item.unit.convert(take, unit)!);
        if (still < 0) still = 0;
        final left = roundQuantity(have - take);
        if (left <= 0) {
          remaining.remove(item.id);
        } else {
          remaining[item.id] = item.copyWith(quantity: left);
        }
      }
      result.add(KitchenAllocation(
          requirement: requirement,
          match: match,
          uses: uses,
          shortfall: still));
    }
    return result;
  }

  /// Merges duplicate requirements for the same food and stock selection,
  /// keeping the first requirement's unit.
  List<IngredientRequirement> _combine(
      Iterable<IngredientRequirement> requirements) {
    final byKey =
        <(String, String, UnitDimension, String?), IngredientRequirement>{};
    for (final requirement in requirements) {
      if (!requirement.hasAmount) {
        throw ArgumentError(
            'Deficits need an amount and unit for ${requirement.name}.');
      }
      final brand = requirement.brand?.toLowerCase() ?? '';
      final key = (
        requirement.foodRecordId ??
            KitchenMatcher.identityKey(requirement.name),
        brand,
        requirement.unit!.dimension,
        requirement.kitchenItemId,
      );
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
        brand: existing.brand,
        kitchenItemId: existing.kitchenItemId,
      );
    }
    return byKey.values.toList();
  }
}
