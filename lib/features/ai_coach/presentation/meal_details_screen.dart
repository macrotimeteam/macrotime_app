import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/presentation/meal_nutrition_summary_card.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';
import 'package:macro_time/core/widgets/nutrition_facts_panel.dart';

class MealDetailsScreen extends StatelessWidget {
  const MealDetailsScreen({super.key, required this.meal});
  final MealPreview meal;

  Widget _surface(Widget child) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(18)),
        child: child,
      );

  Widget _heading(String text) => Semantics(
      header: true,
      child: Text(text,
          style: AppFonts.sectionHeading
              .copyWith(color: AppColors.pine, fontSize: 20)));

  @override
  Widget build(BuildContext context) {
    final time = meal.time == null
        ? null
        : TimeOfDay(
                hour: int.parse(meal.time!.split(':')[0]),
                minute: int.parse(meal.time!.split(':')[1]))
            .format(context);
    final nutrition = meal.nutrition;
    if (meal.source case final source?) {
      return Scaffold(
        backgroundColor: AppColors.ivory,
        appBar: AppBar(title: const Text('Meal details')),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              MealNutritionSummaryCard(
                  name: meal.name,
                  nutrition: NutritionValues(
                    calories: nutrition['calories']!,
                    protein: nutrition['protein']!,
                    fat: nutrition['fat']!,
                    carbs: nutrition['carbs']!,
                  )),
              const SizedBox(height: 12),
              _surface(Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        [meal.slot.toUpperCase(), if (time != null) time]
                            .join(' · '),
                        style: AppFonts.body.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppColors.pine)),
                    if (meal.date != null)
                      Text(MaterialLocalizations.of(context)
                          .formatFullDate(meal.date!)),
                    const SizedBox(height: 6),
                    Text('Serving: ${meal.serving}'),
                    Text('Nutrition source: ${source.name}'),
                  ])),
              const SizedBox(height: 16),
              NutritionFactsPanel(
                  nutrition: nutrition.values,
                  serving: meal.serving,
                  showMissingAsZero: true),
            ],
          ),
        ),
      );
    }
    final metrics = [
      ('Calories', numberLabel(nutrition['calories']!), 'cal'),
      ('Protein', numberLabel(nutrition['protein']!), 'g'),
      ('Carbs', numberLabel(nutrition['carbs']!), 'g'),
      ('Fat', numberLabel(nutrition['fat']!), 'g'),
    ];
    return Scaffold(
        backgroundColor: AppColors.ivory,
        appBar: AppBar(title: const Text('Meal details')),
        body: SafeArea(
            top: false,
            child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  _surface(Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            [meal.slot.toUpperCase(), if (time != null) time]
                                .join(' · '),
                            style: AppFonts.body.copyWith(
                                color: AppColors.pine,
                                fontSize: 13,
                                fontWeight: FontWeight.w700)),
                        if (meal.date != null) ...[
                          const SizedBox(height: 4),
                          Text(MaterialLocalizations.of(context)
                              .formatFullDate(meal.date!)),
                        ],
                        const SizedBox(height: 10),
                        Semantics(
                            header: true,
                            child: Text(meal.name,
                                style: AppFonts.sectionHeading
                                    .copyWith(color: AppColors.charcoal))),
                        const SizedBox(height: 10),
                        Text('Serving: ${meal.serving}', style: AppFonts.body),
                      ])),
                  const SizedBox(height: 16),
                  _surface(Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _heading('Nutrition summary'),
                        const SizedBox(height: 10),
                        Wrap(spacing: 12, runSpacing: 12, children: [
                          for (final metric in metrics)
                            ConstrainedBox(
                                constraints:
                                    const BoxConstraints(minWidth: 100),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(metric.$1,
                                          style: AppFonts.body.copyWith(
                                              color: AppColors.sage,
                                              fontSize: 12)),
                                      Text('${metric.$2} ${metric.$3}',
                                          style: AppFonts.body.copyWith(
                                              color: AppColors.pine,
                                              fontWeight: FontWeight.w700)),
                                    ])),
                        ]),
                        const SizedBox(height: 10),
                        Text(
                            'Preview only · Estimated nutrition. Review ingredients and portions. Nothing has been saved.',
                            style: AppFonts.body
                                .copyWith(color: AppColors.sage, fontSize: 12)),
                      ])),
                  const SizedBox(height: 16),
                  _surface(Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _heading('Ingredients'),
                        const SizedBox(height: 4),
                        Text('For ${meal.serving}',
                            style: AppFonts.body
                                .copyWith(color: AppColors.sage, fontSize: 13)),
                        for (final ingredient in meal.ingredients)
                          Padding(
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                        child: Text(
                                            '${ingredient.name}${ingredient.preparation == null ? '' : ', ${ingredient.preparation}'}',
                                            style: AppFonts.body)),
                                    const SizedBox(width: 10),
                                    Text(
                                        '${numberLabel(ingredient.amount)} ${ingredient.unit}',
                                        style: AppFonts.body.copyWith(
                                            color: AppColors.pine,
                                            fontWeight: FontWeight.w700)),
                                  ])),
                      ])),
                  const SizedBox(height: 16),
                  _surface(Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _heading('Instructions'),
                        const SizedBox(height: 6),
                        for (var i = 0; i < meal.instructions.length; i++)
                          Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('${i + 1}.',
                                        style: AppFonts.body.copyWith(
                                            color: AppColors.pine,
                                            fontWeight: FontWeight.w700)),
                                    const SizedBox(width: 10),
                                    Expanded(
                                        child: Text(meal.instructions[i],
                                            style: AppFonts.body)),
                                  ])),
                      ])),
                  const SizedBox(height: 18),
                  NutritionFactsPanel(
                    nutrition: nutrition.values,
                    serving: meal.serving,
                    servingsDescription: '1 serving per recipe',
                    sourceNote: 'Estimated from food database values.',
                  ),
                ])));
  }
}
