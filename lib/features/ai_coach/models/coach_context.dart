/// Optional summaries supplied by feature owners, independent of their storage.
class CoachContext {
  const CoachContext(
      {this.profile,
      this.nutritionGoals,
      this.todayNutrition,
      this.schedule,
      this.kitchenSummary,
      this.healthSummary});
  final String? profile;
  final String? nutritionGoals;
  final String? todayNutrition;
  final String? schedule;
  final String? kitchenSummary;
  final String? healthSummary;
}

abstract interface class CoachContextProvider {
  Future<CoachContext> load();
}
