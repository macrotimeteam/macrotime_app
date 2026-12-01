import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';

String _amount(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);

class MealNutritionSummaryCard extends StatelessWidget {
  const MealNutritionSummaryCard(
      {super.key, required this.name, required this.nutrition});

  final String name;
  final NutritionValues? nutrition;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totals = nutrition;
    return DecoratedBox(
      decoration: BoxDecoration(
          color: AppColors.pine, borderRadius: BorderRadius.circular(22)),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (name.isNotEmpty)
              Semantics(
                header: true,
                child: Text(name,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(color: Colors.white)),
              ),
            if (totals != null) ...[
              if (name.isNotEmpty) const SizedBox(height: 12),
              Text('For this portion',
                  style: theme.textTheme.labelLarge
                      ?.copyWith(color: const Color(0xFFD6E5D8))),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                      child: Text(_amount(totals.calories),
                          style: theme.textTheme.displaySmall?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w800))),
                  const SizedBox(width: 7),
                  Text('kcal',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(color: const Color(0xFFD6E5D8))),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (label, value, color) in [
                    ('Protein', totals.protein, AppColors.gold),
                    ('Fat', totals.fat, const Color(0xFFB7D4B6)),
                    ('Carbs', totals.carbs, const Color(0xFFA8D7C5)),
                  ])
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(12)),
                      child: Text('$label ${_amount(value)} g',
                          style: theme.textTheme.labelLarge
                              ?.copyWith(color: color)),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
