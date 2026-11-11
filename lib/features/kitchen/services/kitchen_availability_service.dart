import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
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

class KitchenAvailabilityService implements KitchenAvailabilityProvider {
  KitchenAvailabilityService(
    this._snapshots, {
    KitchenMatcher matcher = const KitchenMatcher(),
  })  : _matcher = matcher,
        _deficits = DeficitCalculator(matcher);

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

  @override
  Future<KitchenPlanningHints> planningHints({int limit = 40}) async {
    final items = (await _items()).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    String describe(KitchenItem item) =>
        '${item.name} (${item.quantityLabel}, ${item.area.label})';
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
