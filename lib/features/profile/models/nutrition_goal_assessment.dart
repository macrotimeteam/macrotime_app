import 'nutrition_goals.dart';

enum EnergyEquation { female, male }

enum DailyActivity {
  inactive('Mostly seated',
      'Mostly seated, with very little exercise or active travel.'),
  lowActive('Lightly active',
      'Some walking, active chores, or light exercise most days.'),
  active('Active',
      'Regular moderate activity or physically active work most days.'),
  veryActive('Very active',
      'Physically demanding work or frequent, sustained hard training.');

  const DailyActivity(this.label, this.description);
  final String label, description;
}

enum WeightGoal {
  maintain('Maintain weight', 0),
  lose('Lose weight', -250),
  gain('Gain weight', 250),
  recompose('Lose fat and gain muscle', 0);

  const WeightGoal(this.label, this.calorieAdjustment);
  final String label;
  final int calorieAdjustment;
  bool get usesTargetWeight => this == lose || this == gain;
}

class NutritionGoalAssessment {
  const NutritionGoalAssessment({
    required this.age,
    required this.equation,
    required this.heightCm,
    required this.weightKg,
    required this.goal,
    required this.targetKg,
    required this.workoutsPerWeek,
    required this.activity,
    required this.metric,
    this.birthDate,
  });

  final int age, workoutsPerWeek;
  final EnergyEquation equation;
  final double heightCm, weightKg, targetKg;
  final WeightGoal goal;
  final DailyActivity activity;
  final bool metric;
  final DateTime? birthDate;

  static const kilogramsPerPound = 0.45359237;
  static const centimetersPerInch = 2.54;

  factory NutritionGoalAssessment.fromMap(Map<String, dynamic> data) =>
      NutritionGoalAssessment(
        age: data['age'] as int,
        birthDate: DateTime.tryParse(data['birthDate'] as String? ?? ''),
        equation: EnergyEquation.values.byName(data['equation'] as String),
        heightCm: (data['heightCm'] as num).toDouble(),
        weightKg: (data['weightKg'] as num).toDouble(),
        goal: WeightGoal.values.byName(data['goal'] as String),
        targetKg: (data['targetKg'] as num).toDouble(),
        workoutsPerWeek: data['workoutsPerWeek'] as int,
        activity: DailyActivity.values.byName(data['activity'] as String),
        metric: data['metric'] as bool,
      );

  Map<String, Object> toMap() => {
        'age': age,
        if (birthDate case final day?)
          'birthDate': day.toIso8601String().split('T').first,
        'equation': equation.name,
        'heightCm': heightCm,
        'weightKg': weightKg,
        'goal': goal.name,
        'targetKg': targetKg,
        'workoutsPerWeek': workoutsPerWeek,
        'activity': activity.name,
        'metric': metric,
      };

  static int ageOn(DateTime birthDate, DateTime day) {
    final hadBirthday = day.month > birthDate.month ||
        (day.month == birthDate.month && day.day >= birthDate.day);
    return day.year - birthDate.year - (hadBirthday ? 0 : 1);
  }

  String? get validationError {
    if (age < 19 ||
        age > 120 ||
        workoutsPerWeek < 0 ||
        workoutsPerWeek > 7 ||
        !heightCm.isFinite ||
        heightCm < 100 ||
        heightCm > 250 ||
        !weightKg.isFinite ||
        weightKg < 30 ||
        weightKg > 350 ||
        !targetKg.isFinite ||
        targetKg < 30 ||
        targetKg > 350) {
      return 'Check your age, height, weight, and activity answers.';
    }
    if ((goal == WeightGoal.lose && targetKg >= weightKg) ||
        (goal == WeightGoal.gain && targetKg <= weightKg)) {
      return goal == WeightGoal.lose
          ? 'Choose a target below your current weight or switch to Maintain.'
          : 'Choose a target above your current weight or switch to Maintain.';
    }
    if (goal == WeightGoal.lose &&
        targetKg / (heightCm / 100 * heightCm / 100) < 18.5) {
      return 'Choose a different goal. This estimator skips weight-loss targets in the underweight range.';
    }
    return null;
  }

  double get estimatedMaintenanceCalories {
    // National Academies 2023 Dietary Reference Intakes for Energy, Table 5-16.
    // https://www.nationalacademies.org/read/26818/chapter/7
    final (intercept, ageFactor, heightFactor, weightFactor) =
        switch ((equation, activity)) {
      (EnergyEquation.male, DailyActivity.inactive) => (
          753.07,
          10.83,
          6.50,
          14.10
        ),
      (EnergyEquation.male, DailyActivity.lowActive) => (
          581.47,
          10.83,
          8.30,
          14.94
        ),
      (EnergyEquation.male, DailyActivity.active) => (
          1004.82,
          10.83,
          6.52,
          15.91
        ),
      (EnergyEquation.male, DailyActivity.veryActive) => (
          -517.88,
          10.83,
          15.61,
          19.11
        ),
      (EnergyEquation.female, DailyActivity.inactive) => (
          584.90,
          7.01,
          5.72,
          11.71
        ),
      (EnergyEquation.female, DailyActivity.lowActive) => (
          575.77,
          7.01,
          6.60,
          12.14
        ),
      (EnergyEquation.female, DailyActivity.active) => (
          710.25,
          7.01,
          6.54,
          12.34
        ),
      (EnergyEquation.female, DailyActivity.veryActive) => (
          511.83,
          7.01,
          9.07,
          12.56
        ),
    };
    return intercept -
        ageFactor * age +
        heightFactor * heightCm +
        weightFactor * weightKg;
  }

  NutritionGoals calculate() {
    if (validationError case final error?) throw ArgumentError(error);
    final calories =
        ((estimatedMaintenanceCalories + goal.calorieAdjustment) / 10).round() *
            10.0;
    // Keep only estimates within the app's supported range. Applying a floor
    // could otherwise turn a requested energy deficit into a surplus.
    if (calories < 1200 || calories > 8000) {
      throw ArgumentError(
          'This estimate is outside the range MacroTime can use. Review your answers or keep your current goals.');
    }
    // App starter split within the adult DRI ranges. Assign rounding to carbs.
    // A weight-based starting target for resistance training. Keep it within
    // the adult macronutrient range at the extremes of the estimator.
    // https://pubmed.ncbi.nlm.nih.gov/28698222/
    final protein = (goal == WeightGoal.recompose
            ? (weightKg * 1.6).clamp(calories * .10 / 4, calories * .35 / 4)
            : calories * .25 / 4)
        .roundToDouble();
    final fat = (calories * .30 / 9).roundToDouble();
    return NutritionGoals(
        calories: calories,
        protein: protein,
        fat: fat,
        carbs: ((calories - protein * 4 - fat * 9) / 4).roundToDouble());
  }
}
