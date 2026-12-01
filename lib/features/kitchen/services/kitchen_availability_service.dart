import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/kitchen/services/deficit_calculator.dart';
import 'package:macro_time/features/kitchen/services/kitchen_matcher.dart';

/// Lightweight, AI-friendly summary of what is in the Kitchen.
///
/// These are *hints*: planning may prefer foods on hand, but must not limit
/// meal ideas to them. Anything missing becomes a grocery deficit instead.
class KitchenPlanningHints {
  const KitchenPlanningHints({
    required this.onHand,
    required this.runningLow,
  });

  /// e.g. ["Eggs (6 count, Fridge)", "Rice (500 g, Pantry)"]
  final List<String> onHand;
  final List<String> runningLow;

  bool get isEmpty => onHand.isEmpty;

  Map<String, Object> toJson() => {
        'onHand': onHand,
        'runningLow': runningLow,
        'usage': 'Prefer these when it fits; do not limit meal ideas to them.',
      };
}

/// The contract AI planning (Arthur) and recipes use to ask about Kitchen
/// availability without writing their own matching or deficit logic.
abstract interface class KitchenAvailabilityProvider {
  Future<KitchenMatch> match(IngredientRequirement requirement);
  Future<List<KitchenMatch>> matchAll(
      Iterable<IngredientRequirement> requirements);
  Future<List<GroceryDeficit>> deficits(
      Iterable<IngredientRequirement> requirements);
  Future<KitchenPlanningHints> planningHints({int limit = 40});
}

/// Result of [KitchenUsageService.useIngredients].
class KitchenUsageResult {
  KitchenUsageResult({
    required this.applied,
    required Iterable<KitchenUse> used,
    required Iterable<KitchenAllocation> notCovered,
  })  : used = List.unmodifiable(used),
        notCovered = List.unmodifiable(notCovered);

  /// False when this operation had already been applied (a retry/double tap);
  /// nothing was used again.
  final bool applied;

  /// What was taken from the Kitchen, in each item's own unit.
  final List<KitchenUse> used;

  /// Requirements (fully or partly) not taken from the Kitchen: missing, short,
  /// or uncertain matches the user should confirm. Uncertain food is never
  /// consumed automatically.
  final List<KitchenAllocation> notCovered;
}

/// Removes the ingredients of a cooked or logged meal from the Kitchen.
abstract interface class KitchenUsageService {
  /// [operationId] must be stable for the action (e.g. the Meal Log entry or
  /// confirmed plan meal ID) so retries never remove food twice.
  Future<KitchenUsageResult> useIngredients(
    String operationId,
    Iterable<IngredientRequirement> requirements,
  );
}

class KitchenAvailabilityService
    implements KitchenAvailabilityProvider, KitchenUsageService {
  KitchenAvailabilityService(
    this._snapshots, {
    KitchenMatcher matcher = const KitchenMatcher(),
  })  : _matcher = matcher,
        _deficits = DeficitCalculator(matcher);

  /// The app's shared Kitchen.
  factory KitchenAvailabilityService.shared() =>
      KitchenAvailabilityService(KitchenRepository.shared);

  final KitchenSnapshotProvider _snapshots;
  final KitchenMatcher _matcher;
  final DeficitCalculator _deficits;

  Future<List<KitchenItem>> _items() async =>
      (await _snapshots.readSnapshot()).items;

  @override
  Future<KitchenMatch> match(IngredientRequirement requirement) async =>
      _matcher.match(requirement, await _items());

  @override
  Future<List<KitchenMatch>> matchAll(
          Iterable<IngredientRequirement> requirements) async =>
      _matcher.matchAll(requirements, await _items());

  @override
  Future<List<GroceryDeficit>> deficits(
          Iterable<IngredientRequirement> requirements) async =>
      _deficits.calculate(requirements, await _items());

  /// Requirements need amounts. Only confidently matched food is used, up to
  /// what is on hand (partial use); the rest is returned in
  /// [KitchenUsageResult.notCovered]. Needs a [KitchenRepository] snapshot
  /// source, since it writes.
  @override
  Future<KitchenUsageResult> useIngredients(
    String operationId,
    Iterable<IngredientRequirement> requirements,
  ) async {
    final repository = _snapshots;
    if (repository is! KitchenRepository) {
      throw StateError('Using ingredients needs the Kitchen repository.');
    }
    final allocations =
        _deficits.allocate(requirements, (await _items()).toList());
    final used = [for (final a in allocations) ...a.uses];
    final applied = await repository.consumeAll(operationId, [
      for (final use in used)
        KitchenConsumption(
            itemId: use.item.id, amount: use.amount, unit: use.item.unit),
    ]);
    return KitchenUsageResult(
      applied: applied,
      used: applied ? used : const [],
      notCovered: [
        for (final a in allocations)
          if (a.shortfall > 0) a
      ],
    );
  }

  @override
  Future<KitchenPlanningHints> planningHints({int limit = 40}) async {
    final items = (await _items()).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    String describe(KitchenItem item) => '${item.name}'
        '${item.brand == null ? '' : ' by ${item.brand}'}'
        ' (${item.quantityLabel}, ${item.area.label})';
    return KitchenPlanningHints(
      onHand: items.take(limit).map(describe).toList(),
      runningLow: items
          .where((item) => item.isLowStock)
          .take(limit)
          .map(describe)
          .toList(),
    );
  }
}
