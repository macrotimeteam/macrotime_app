import 'package:flutter/material.dart';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';

/// FDA adult/age 4+ reference values, not personalized macro goals.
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
  ('protein', 'Protein', 'g', 50, 0),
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
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: Colors.black, width: 2)),
        child: DefaultTextStyle(
            style:
                const TextStyle(color: Colors.black, fontSize: 14, height: 1.3),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Nutrition Facts',
                      style:
                          TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
                  const Divider(color: Colors.black),
                  Text('Serving size: $serving'),
                  const Divider(color: Colors.black, thickness: 6),
                  const Text('Amount per serving · Estimated'),
                  Text('Calories ${numberLabel(nutrition['calories']!)}',
                      style: const TextStyle(
                          fontSize: 26, fontWeight: FontWeight.w800)),
                  const Divider(color: Colors.black, thickness: 3),
                  const Text('% Daily Value*', textAlign: TextAlign.right),
                  for (final row in nutritionRows)
                    if (nutrition[row.$1] case final amount?) ...[
                      const Divider(color: Colors.black, height: 8),
                      Padding(
                          padding: EdgeInsets.only(left: row.$5 * 10),
                          child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                    child: Text(
                                        '${row.$2} ${numberLabel(amount)} ${row.$3}',
                                        style: TextStyle(
                                            fontWeight: row.$5 == 0
                                                ? FontWeight.w700
                                                : FontWeight.normal))),
                                if (row.$4 != null) ...[
                                  const SizedBox(width: 8),
                                  Flexible(
                                      child: Text(
                                          '${(amount / row.$4! * 100).round()}%',
                                          textAlign: TextAlign.right))
                                ],
                              ])),
                    ],
                  const Divider(color: Colors.black, thickness: 3),
                  const Text(
                      '* Estimated percentages use standard adult Daily Values and a 2,000 calorie diet. Unknown nutrients are omitted. These estimates are not a verified food label.',
                      style: TextStyle(fontSize: 12)),
                ])),
      );
}
