import 'package:macro_time/features/dashboard/models/dashboard_summary.dart';

abstract class DashboardRepository {
  Future<DashboardSummary> load(DateTime date);
}

class SampleDashboardRepository implements DashboardRepository {
  const SampleDashboardRepository();

  // Reuse one sample total per date in both daily and weekly summaries.
  // day % 3 selects index 0, 1, or 2 from these sample values.
  int _caloriesFor(DateTime date) => [1460, 1720, 1280][date.day % 3];

  @override
  Future<DashboardSummary> load(DateTime date) async {
    final day = DateTime(date.year, date.month, date.day);
    final variant = day.day % 3;
    //before with AI help i used final calories = [1460, 1720, 1280][variant];, but i figured that that needed to
    //be altered so the selected day uses the same calculation as the history chart.
    final calories = _caloriesFor(day);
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
        // i want to use the date itself and not the positon for displaying week
        return DayActivity(d, _caloriesFor(d));
      }),
    );
  }
}
