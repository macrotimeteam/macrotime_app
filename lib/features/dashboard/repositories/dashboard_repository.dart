import 'package:macro_time/features/dashboard/models/dashboard_summary.dart';

abstract class DashboardRepository {
  Future<DashboardSummary> load(DateTime date);
}

/// Deterministic, in-memory fixtures. No Firebase, accounts, or device storage.
/// This adapter is deliberately local to Dashboard, not a shared domain API.
class SampleDashboardRepository implements DashboardRepository {
  const SampleDashboardRepository();

  @override
  Future<DashboardSummary> load(DateTime date) async {
    final day = DateTime(date.year, date.month, date.day);
    final variant = day.day % 3;
    final calories = [1460, 1720, 1280][variant];
    return DashboardSummary(
      date: day,
      energy: NutrientSummary('Calories', calories, 2200, 'kcal'),
      macros: [
        NutrientSummary('Protein', [98, 120, 82][variant], 150, 'g'),
        NutrientSummary('Carbs', [168, 190, 148][variant], 250, 'g'),
        NutrientSummary('Fat', [44, 53, 40][variant], 70, 'g'),
      ],
      meals: [
        const MealSummary(
          name: 'Greek yogurt & berries',
          time: '8:30 AM',
          portion: '1 bowl',
          calories: 380,
          description:
              'Greek yogurt, mixed berries, oats and a drizzle of honey.',
        ),
        MealSummary(
          name: 'Chicken harvest bowl',
          time: '12:45 PM',
          portion: '1 bowl',
          calories: calories - 560,
          description:
              'Grilled chicken, brown rice, roasted vegetables and avocado.',
        ),
        const MealSummary(
          name: 'Apple & almond butter',
          time: '3:00 PM',
          portion: '1 apple · 1 tbsp almond butter',
          calories: 180,
          description: 'A crisp apple with a spoonful of almond butter.',
        ),
      ],
      week: List.generate(7, (index) {
        final d = DateTime(day.year, day.month, day.day - 6 + index);
        return DayActivity(
          d,
          index == 6 ? calories : [1860, 2100, 1940, 2250, 1780, 2020][index],
        );
      }),
    );
  }
}
