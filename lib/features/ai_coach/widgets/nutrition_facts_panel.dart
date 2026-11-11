import 'package:flutter/material.dart';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';

/// FDA adult/age 4+ Daily Values, never the user's personal targets.
/// https://www.fda.gov/food/nutrition-facts-label/daily-value-nutrition-and-supplement-facts-labels
const nutritionRows = <(String, String, String, double?, int)>[
  ('fat', 'Total Fat', 'g', 78, 0),
  ('saturatedFat', 'Saturated Fat', 'g', 20, 1),
  ('transFat', 'Trans Fat', 'g', null, 1),
  ('cholesterol', 'Cholesterol', 'mg', 300, 0),
  ('sodium', 'Sodium', 'mg', 2300, 0),
  ('carbs', 'Total Carbohydrate', 'g', 275, 0),
  ('fiber', 'Dietary Fiber', 'g', 28, 1),
  ('totalSugars', 'Total Sugars', 'g', null, 1),
  ('addedSugars', 'Includes Added Sugars', 'g', 50, 2),
  ('protein', 'Protein', 'g', null, 0),
  ('vitaminD', 'Vitamin D', 'mcg', 20, 0),
  ('calcium', 'Calcium', 'mg', 1300, 0),
  ('iron', 'Iron', 'mg', 18, 0),
  ('potassium', 'Potassium', 'mg', 4700, 0),
];

class NutritionFactsPanel extends StatelessWidget {
  const NutritionFactsPanel(
      {super.key, required this.nutrition, required this.serving});
  final MealNutrition nutrition;
  final String serving;

  Widget _rule(double thickness) => Container(
      height: thickness,
      color: Colors.black,
      margin: const EdgeInsets.symmetric(vertical: 4));

  Widget _nutrient((String, String, String, double?, int) row) {
    final amount = nutrition[row.$1];
    final value = amount == null ? '—' : '${numberLabel(amount)} ${row.$3}';
    final percent = row.$4 == null
        ? null
        : amount == null
            ? '—'
            : '${(amount / row.$4! * 100).round()}%';
    return Column(children: [
      _rule(1),
      Padding(
          padding: EdgeInsets.fromLTRB(row.$5 * 11.0, 2, 0, 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
                child: Text('${row.$2} $value',
                    style: TextStyle(
                        fontWeight: row.$5 == 0
                            ? FontWeight.w700
                            : FontWeight.normal))),
            if (percent != null) ...[
              const SizedBox(width: 8),
              Text(percent,
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ]
          ])),
    ]);
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: Colors.black, width: 3)),
        child: DefaultTextStyle(
            style:
                const TextStyle(color: Colors.black, fontSize: 14, height: 1.2),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Nutrition Facts',
                      style: TextStyle(
                          fontSize: 30,
                          height: 1.05,
                          fontWeight: FontWeight.w900)),
                  _rule(1),
                  const Text('1 serving per recipe'),
                  const SizedBox(height: 3),
                  Text('Serving size $serving',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  _rule(8),
                  const Text('Amount per serving',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    const Expanded(
                        child: Text('Calories',
                            style: TextStyle(
                                fontSize: 26, fontWeight: FontWeight.w900))),
                    Text(numberLabel(nutrition['calories']!),
                        style: const TextStyle(
                            fontSize: 35, fontWeight: FontWeight.w900)),
                  ]),
                  _rule(8),
                  const Text('% Daily Value*',
                      textAlign: TextAlign.right,
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  for (final row in nutritionRows) ...[
                    if (row.$1 == 'vitaminD') _rule(5),
                    _nutrient(row),
                  ],
                  _rule(3),
                  const Text(
                      '* The % Daily Value (DV) tells you how much a nutrient in a serving of food contributes to a daily diet. 2,000 calories a day is used for general nutrition advice.',
                      style: TextStyle(fontSize: 11)),
                  const SizedBox(height: 8),
                  const Text(
                      'Estimated from food database values. — means unavailable, not zero. This is not a certified food label.',
                      style: TextStyle(fontSize: 11)),
                ])),
      );
}
