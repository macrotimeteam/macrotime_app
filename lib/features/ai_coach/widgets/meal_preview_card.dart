import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';

class MealPreviewCard extends StatelessWidget {
  const MealPreviewCard({super.key, required this.meal, required this.onTap});
  final MealPreview meal;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Review ${meal.slot}, ${meal.name}',
        child: Card(
          margin: const EdgeInsets.symmetric(vertical: 5),
          color: Colors.white,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(16),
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
                                    fontWeight: FontWeight.w700)),
                            if (meal.time != null)
                              Text(TimeOfDay(
                                      hour: int.parse(meal.time!.split(':')[0]),
                                      minute:
                                          int.parse(meal.time!.split(':')[1]))
                                  .format(context)),
                          ]),
                      const SizedBox(height: 6),
                      Row(children: [
                        Expanded(
                            child: Text(meal.name,
                                style: AppFonts.body
                                    .copyWith(fontWeight: FontWeight.w700))),
                        const ExcludeSemantics(
                            child: Icon(Icons.chevron_right,
                                color: AppColors.pine))
                      ]),
                      const SizedBox(height: 6),
                      Text(meal.nutrition.macroSummary,
                          style: AppFonts.body.copyWith(color: AppColors.sage)),
                    ]),
              )),
        ),
      );
}
