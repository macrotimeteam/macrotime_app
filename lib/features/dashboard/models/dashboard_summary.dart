/// Dashboard-only view data. Feature owners will supply real summaries later.
/// A null value means unknown nutrition, never zero.
class NutrientSummary {
  const NutrientSummary(this.label, this.amount, this.goal, this.unit);
  final String label;
  final int? amount;
  final int? goal;
  final String unit;

  double? get progress => amount == null || goal == null || goal! <= 0
      ? null
      : (amount! / goal!).clamp(0.0, 1.0);
  int? get remaining => amount == null || goal == null ? null : goal! - amount!;
}

class MealSummary {
  const MealSummary({
    required this.name,
    required this.time,
    required this.portion,
    required this.calories,
    required this.description,
  });
  final String name;
  final String time;
  final String portion;
  final int? calories;
  final String description;
}

class DayActivity {
  const DayActivity(this.date, this.calories);
  final DateTime date;
  final int? calories;
}

class DashboardSummary {
  const DashboardSummary({
    required this.date,
    required this.energy,
    required this.macros,
    required this.meals,
    required this.week,
    this.plannedMeals = const [],
  });
  final DateTime date;
  final NutrientSummary energy;
  final List<NutrientSummary> macros;
  final List<MealSummary> meals;
  final List<MealSummary> plannedMeals;
  final List<DayActivity> week;
}

enum DashboardPreview { sample, empty, unavailable, loading }
