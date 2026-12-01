import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/core/widgets/food_icon.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';

class MealPreviewCard extends StatelessWidget {
  const MealPreviewCard(
      {super.key, required this.meal, required this.onTap, this.orderBrand});
  final MealPreview meal;
  final VoidCallback onTap;
  final String? orderBrand;
  @override
  Widget build(BuildContext context) {
    final brand = meal.brand ?? orderBrand;
    final name = meal.itemName(brand);
    final largeText = MediaQuery.textScalerOf(context).scale(16.5) > 16.5 * 1.3;
    return Semantics(
      button: true,
      label: 'Review ${meal.slot}, ${meal.name}',
      child: Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text(meal.slot.toUpperCase(),
                              style: AppFonts.body.copyWith(
                                  color: AppColors.pine,
                                  fontSize: 11.5,
                                  height: 1.2,
                                  letterSpacing: .5,
                                  fontWeight: FontWeight.w700)),
                          if (meal.time != null)
                            Text(
                                TimeOfDay(
                                        hour:
                                            int.parse(meal.time!.split(':')[0]),
                                        minute:
                                            int.parse(meal.time!.split(':')[1]))
                                    .format(context),
                                style: AppFonts.body.copyWith(
                                    fontSize: 12.5,
                                    height: 1.2,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.sage)),
                        ]),
                    const SizedBox(height: 4),
                    if (brand != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(brand,
                            style: AppFonts.body.copyWith(
                              fontSize: 11.5,
                              letterSpacing: .45,
                              fontWeight: FontWeight.w600,
                            )),
                      ),
                    Row(children: [
                      FoodIcon.named(name,
                          ingredients: [
                            for (final ingredient in meal.ingredients)
                              ingredient.displayName ?? ingredient.name,
                            if (brand != null) brand,
                          ],
                          size: 35),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name,
                                maxLines: largeText ? null : 2,
                                overflow: largeText
                                    ? TextOverflow.visible
                                    : TextOverflow.ellipsis,
                                style: AppFonts.body.copyWith(
                                    fontSize: 16.5,
                                    height: 1.25,
                                    fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            Text(meal.nutrition.macroSummary,
                                style: AppFonts.body.copyWith(
                                    fontSize: 13,
                                    height: 1.3,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.sage)),
                          ],
                        ),
                      ),
                      const ExcludeSemantics(
                          child: Icon(Icons.chevron_right,
                              size: 18, color: AppColors.pine))
                    ]),
                  ]),
            )),
      ),
    );
  }
}
