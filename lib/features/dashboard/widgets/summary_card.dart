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
          remaining == null
              ? 'No nutrition data yet'
              : remaining < 0
                  ? '${-remaining} kcal above sample goal'
                  : '$remaining kcal remaining',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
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
              semanticsLabel: 'Sample calorie goal',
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
          if (box.maxWidth < 275 ||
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
              const SizedBox(height: 9),
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: LinearProgressIndicator(
                  value: macros[i].progress ?? 0,
                  minHeight: 7,
                  backgroundColor: AppColors.ivory,
                  color: [
                    AppColors.pine,
                    AppColors.gold,
                    AppColors.coral
                  ][i % 3],
                  semanticsLabel: macros[i].label,
                ),
              ),
            ],
          ],
        ),
      );
}
