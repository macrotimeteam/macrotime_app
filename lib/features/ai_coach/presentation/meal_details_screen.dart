import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';
import 'package:macro_time/features/ai_coach/widgets/nutrition_facts_panel.dart';

class MealDetailsScreen extends StatelessWidget {
  const MealDetailsScreen({super.key, required this.meal});
  final MealPreview meal;
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.ivory,
        appBar: AppBar(title: const Text('Meal details')),
        body: SafeArea(
            top: false,
            child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  Text(
                      [
                        meal.slot.toUpperCase(),
                        if (meal.time != null) meal.time!
                      ].join(' · '),
                      style: AppFonts.body),
                  if (meal.date != null)
                    Text(MaterialLocalizations.of(context)
                        .formatFullDate(meal.date!)),
                  const SizedBox(height: 8),
                  Text(meal.name, style: AppFonts.sectionHeading),
                  const SizedBox(height: 12),
                  Text(meal.nutrition.macroSummary, style: AppFonts.body),
                  const SizedBox(height: 8),
                  const Text(
                      'Preview only · Estimated nutrition. Review ingredients and portions. Nothing has been saved.'),
                  const SizedBox(height: 24),
                  Semantics(
                      header: true,
                      child: const Text('Ingredients',
                          style: AppFonts.sectionHeading)),
                  Text('For ${meal.serving}'),
                  for (final ingredient in meal.ingredients)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                            '${numberLabel(ingredient.amount)} ${ingredient.unit} ${ingredient.name}${ingredient.preparation == null ? '' : ', ${ingredient.preparation}'}',
                            style: AppFonts.body)),
                  const SizedBox(height: 16),
                  Semantics(
                      header: true,
                      child: const Text('Instructions',
                          style: AppFonts.sectionHeading)),
                  for (var i = 0; i < meal.instructions.length; i++)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text('${i + 1}. ${meal.instructions[i]}',
                            style: AppFonts.body)),
                  const SizedBox(height: 24),
                  NutritionFactsPanel(
                      nutrition: meal.nutrition, serving: meal.serving),
                ])),
      );
}
