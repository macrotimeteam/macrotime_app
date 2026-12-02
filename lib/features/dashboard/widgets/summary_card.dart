import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/dashboard/models/dashboard_summary.dart';

class SummaryCard extends StatelessWidget {
  const SummaryCard({super.key, required this.child, this.dark = false});
  final Widget child;
  final bool dark;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: Material(
          color: dark ? AppColors.pine : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: AppColors.pine.withValues(alpha: .06)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: const EdgeInsets.all(22), child: child),
        ),
      );
}

class EnergyCard extends StatelessWidget {
  const EnergyCard({super.key, required this.energy});
  final NutrientSummary energy;

  @override
  Widget build(BuildContext context) {
    final remaining = energy.remaining;
    String
        remainingText; //remaining text is the text that appears below the energy amount and goal indicating how many calories are remaining or over the goal

    if (energy.goal == null) {
      remainingText = 'Set nutrition goals to see remaining calories';
    } else if (remaining == null) {
      remainingText = 'Nutrition total unavailable';
    } else if (remaining < 0) {
      remainingText = '${-remaining} kcal over goal';
    } else {
      remainingText = '$remaining kcal remaining';
    }
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'DAILY ENERGY',
          style: TextStyle(
            color: Colors.white70,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.8,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          energy.amount?.toString() ?? '—',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 46,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'of ${energy.goal ?? '—'} kcal',
          style: const TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 22),
        Text(
          remainingText,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (energy.planProgressLabel case final planLabel?) ...[
          const SizedBox(height: 8),
          Text(planLabel, style: const TextStyle(color: Colors.white70)),
        ],
      ],
    );
    final ring = SizedBox(
      width: 96,
      height: 96,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: energy.progress ?? 0,
              strokeWidth: 7,
              strokeCap: StrokeCap.round,
              color: AppColors.gold,
              backgroundColor: Colors.white.withValues(alpha: .14),
              semanticsLabel: 'Calorie goal',
            ),
          ),
          const Icon(Icons.restaurant_rounded, color: AppColors.gold, size: 30),
        ],
      ),
    );
    return SummaryCard(
      dark: true,
      child: LayoutBuilder(
        builder: (context, box) {
          if (energy.progress == null ||
              box.maxWidth < 275 ||
              MediaQuery.textScalerOf(context).scale(16) > 24) {
            return content;
          }
          return Row(
            children: [
              Expanded(child: content),
              const SizedBox(width: 18),
              ring,
            ],
          );
        },
      ),
    );
  }
}

class MacroCard extends StatelessWidget {
  const MacroCard({super.key, required this.macros});
  final List<NutrientSummary> macros;
  String _remainingLabel(NutrientSummary nutrient) {
    final remaining = nutrient.remaining;

    if (nutrient.goal == null) {
      return 'Goal not set';
    }

    if (remaining == null) {
      return 'Nutrition total unavailable';
    }

    if (remaining < 0) {
      return '${-remaining} ${nutrient.unit} over goal';
    }

    return '$remaining ${nutrient.unit} remaining';
  }

  @override
  Widget build(BuildContext context) => SummaryCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Your macros',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              'A little balance, meal by meal.',
              style: TextStyle(color: AppColors.sage, fontSize: 13),
            ),
            for (var i = 0; i < macros.length; i++) ...[
              const SizedBox(height: 20),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    macros[i].label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '${macros[i].amount ?? '—'} / ${macros[i].goal ?? '—'} ${macros[i].unit}',
                    style: const TextStyle(color: AppColors.sage),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _remainingLabel(macros[i]),
                style: const TextStyle(color: AppColors.sage),
              ),
              if (macros[i].planProgressLabel case final planLabel?)
                Text(planLabel, style: const TextStyle(color: AppColors.sage)),
              if (macros[i].progress != null) ...[
                const SizedBox(height: 9),
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: LinearProgressIndicator(
                    value: macros[i].progress!,
                    minHeight: 7,
                    backgroundColor: AppColors.ivory,
                    color: [
                      AppColors.pine,
                      AppColors.gold,
                      AppColors.coral,
                    ][i % 3],
                    semanticsLabel: macros[i].label,
                  ),
                ),
              ],
            ],
          ],
        ),
      );
}
