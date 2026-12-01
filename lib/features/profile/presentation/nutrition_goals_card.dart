import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';

class NutritionGoalsCard extends StatelessWidget {
  const NutritionGoalsCard({super.key, required this.goals, this.caption});
  final NutritionGoals goals;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final format = MaterialLocalizations.of(context).formatDecimal;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.pine,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Daily nutrition goals',
              style: theme.textTheme.titleMedium?.copyWith(
                  color: const Color(0xFFE0EAD8), fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(format(goals.calories.round()),
                  style: theme.textTheme.displaySmall?.copyWith(
                      color: Colors.white, fontWeight: FontWeight.w800)),
              const Text('kcal / day',
                  style: TextStyle(color: Color(0xFFE0EAD8))),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (label, amount, color) in [
                ('Protein', goals.protein, AppColors.gold),
                ('Carbs', goals.carbs, const Color(0xFFACDEC2)),
                ('Fat', goals.fat, const Color(0xFFF1B29C)),
              ])
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: Colors.white.withValues(alpha: .10),
                  ),
                  child: Text('$label ${format(amount.round())} g',
                      style:
                          theme.textTheme.labelLarge?.copyWith(color: color)),
                ),
            ],
          ),
          if (caption case final text?) ...[
            const SizedBox(height: 14),
            Text(text,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: const Color(0xFFE0EAD8))),
          ],
        ],
      ),
    );
  }
}
