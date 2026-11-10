import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/services/kitchen_matcher.dart';

KitchenItem item(String name, double quantity, KitchenUnit unit,
        {String id = '', String? foodRecordId}) =>
    KitchenItem(
        id: id.isEmpty ? name : id,
        name: name,
        quantity: quantity,
        unit: unit,
        area: StorageArea.pantry,
        foodRecordId: foodRecordId);

void main() {
  const matcher = KitchenMatcher();

  test('same FoodRecord ID is an exact match even with different names', () {
    final result = matcher.match(
      IngredientRequirement(name: 'Chicken', foodRecordId: 'food-1'),
      [
        item('Store brand breast', 2, KitchenUnit.count, foodRecordId: 'food-1')
      ],
    );
    expect(result.confidence, MatchConfidence.exact);
    expect(result.status, MatchStatus.available);
  });

  test('different FoodRecord IDs never match, even with the same name', () {
    final result = matcher.match(
      IngredientRequirement(name: 'Greek yogurt', foodRecordId: 'brand-a'),
      [item('Greek yogurt', 1, KitchenUnit.count, foodRecordId: 'brand-b')],
    );
    expect(result.confidence, MatchConfidence.none);
    expect(result.status, MatchStatus.missing);
  });

  test('plural, case and noise words still give a high-confidence match', () {
    final result = matcher.match(
      IngredientRequirement(name: 'egg', amount: 2, unit: KitchenUnit.count),
      [item('Large Organic EGGS', 6, KitchenUnit.count)],
    );
    expect(result.confidence, MatchConfidence.high);
    expect(result.status, MatchStatus.available);
    expect(result.availableAmount, 6);
    expect(result.deficit, 0);
  });

  test('extra identifying words stay unresolved instead of guessing', () {
    final result = matcher.match(
      IngredientRequirement(
          name: 'Milk', amount: 250, unit: KitchenUnit.milliliters),
      [item('Chocolate milk', 1, KitchenUnit.liters)],
    );
    expect(result.confidence, MatchConfidence.low);
    expect(result.status, MatchStatus.unresolved);
    expect(result.matchedItems, isEmpty);
    expect(result.candidates.single.name, 'Chocolate milk');
    expect(result.isAvailable, isFalse);
  });

  test('different preparation states never match', () {
    final result = matcher.match(
      IngredientRequirement(
          name: 'Cooked rice', amount: 200, unit: KitchenUnit.grams),
      [item('Rice', 1, KitchenUnit.kilograms)],
    );
    expect(result.status, isNot(MatchStatus.available));
    expect(result.matchedItems, isEmpty);

    final breaded = matcher.match(
      IngredientRequirement(name: 'Chicken breast'),
      [item('Breaded chicken breast', 1, KitchenUnit.count)],
    );
    expect(breaded.status, MatchStatus.unresolved);
  });

  test('mass units convert, totals combine across items, partial is reported',
      () {
    final result = matcher.match(
      IngredientRequirement(
          name: 'Rice', amount: 1, unit: KitchenUnit.kilograms),
      [
        item('Rice', 300, KitchenUnit.grams, id: 'a'),
        item('rice', 200, KitchenUnit.grams, id: 'b'),
      ],
    );
    expect(result.status, MatchStatus.partial);
    expect(result.availableAmount, 0.5);
    expect(result.deficit, 0.5);
  });

  test('count is never converted to weight', () {
    final result = matcher.match(
      IngredientRequirement(
          name: 'Apple', amount: 300, unit: KitchenUnit.grams),
      [item('Apples', 4, KitchenUnit.count)],
    );
    expect(result.status, MatchStatus.unresolved);
    expect(result.availableAmount, isNull);
    expect(result.deficit, isNull);
    expect(result.note, contains('different kind of unit'));
  });

  test('no match reports the full amount as missing', () {
    final result = matcher.match(
      IngredientRequirement(name: 'Salmon', amount: 2, unit: KitchenUnit.count),
      [item('Eggs', 6, KitchenUnit.count)],
    );
    expect(result.status, MatchStatus.missing);
    expect(result.deficit, 2);
  });

  test('identity keys group plural/noise variants together', () {
    expect(KitchenMatcher.identityKey('Organic Tomatoes'),
        KitchenMatcher.identityKey('tomato'));
    expect(KitchenMatcher.identityKey('Berries'),
        KitchenMatcher.identityKey('berry'));
    expect(KitchenMatcher.identityKey('cooked rice'),
        isNot(KitchenMatcher.identityKey('rice')));
  });

  test('requirements validate their inputs', () {
    expect(() => IngredientRequirement(name: ' '), throwsArgumentError);
    expect(() => IngredientRequirement(name: 'Egg', amount: 2),
        throwsArgumentError);
    expect(
        () => IngredientRequirement(
            name: 'Egg', amount: -1, unit: KitchenUnit.count),
        throwsArgumentError);
  });
}
