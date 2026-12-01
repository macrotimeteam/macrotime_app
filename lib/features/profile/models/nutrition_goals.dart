class NutritionGoals {
  static final starter =
      NutritionGoals(calories: 2200, protein: 150, carbs: 250, fat: 70);

  final double calories;
  final double protein;
  final double carbs;
  final double fat;

  NutritionGoals({
    this.calories = 0,
    this.protein = 0,
    this.carbs = 0,
    this.fat = 0,
  }) {
    if (!calories.isFinite || calories < 0 || calories > 100000) {
      throw ArgumentError('Calories must be between 0 and 100000');
    }

    if (!protein.isFinite || protein < 0 || protein > 100000) {
      throw ArgumentError('Protein must be between 0 and 100000');
    }

    if (!carbs.isFinite || carbs < 0 || carbs > 100000) {
      throw ArgumentError('Carbs must be between 0 and 100000');
    }

    if (!fat.isFinite || fat < 0 || fat > 100000) {
      throw ArgumentError('Fat must be between 0 and 100000');
    }
  }

  Map<String, dynamic> toMap() {
    return {
      'calories': calories,
      'protein': protein,
      'carbs': carbs,
      'fat': fat,
    };
  }

  factory NutritionGoals.fromMap(Map<String, dynamic> map) {
    return NutritionGoals(
      calories: (map['calories'] as num?)?.toDouble() ?? 0,
      protein: (map['protein'] as num?)?.toDouble() ?? 0,
      carbs: (map['carbs'] as num?)?.toDouble() ?? 0,
      fat: (map['fat'] as num?)?.toDouble() ?? 0,
    );
  }
}
