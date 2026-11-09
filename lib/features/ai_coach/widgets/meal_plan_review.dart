import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/meal_details_screen.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_preview_card.dart';

class MealPlanReview extends StatelessWidget {
  const MealPlanReview({super.key, required this.plan});
  final MealPlanPreview plan;
  @override
  Widget build(BuildContext context) {
    final dates = plan.meals.map((meal) => meal.date).toSet().toList()
      ..sort((a, b) => a == null
          ? (b == null ? 0 : 1)
          : b == null
              ? -1
              : a.compareTo(b));
    return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Your meal preview', style: AppFonts.sectionHeading),
            const Text('Estimated nutrition · Review only, nothing saved'),
            for (final date in dates) ...[
              Padding(
                  padding: const EdgeInsets.only(top: 16, bottom: 4),
                  child: Semantics(
                      header: true,
                      child: Text(
                          date == null
                              ? 'Meal ideas'
                              : MaterialLocalizations.of(context)
                                  .formatFullDate(date),
                          style: AppFonts.body))),
              for (final meal in plan.meals.where((meal) => meal.date == date))
                MealPreviewCard(
                    meal: meal,
                    onTap: () {
                      FocusScope.of(context).unfocus();
                      Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => MealDetailsScreen(meal: meal)));
                    }),
            ],
          ],
        ));
  }
}
