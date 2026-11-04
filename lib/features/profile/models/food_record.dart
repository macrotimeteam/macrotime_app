class FoodRecord {
  final String id;
  final String name;
  final String type;

  final double servingSize;
  final String servingUnit;
  final double servingsPerContainer;

  final double? calories;
  final double? protein;
  final double? carbs;
  final double? fat;

  FoodRecord({
    required this.id,
    required this.name,
    required this.type,
    required this.servingSize,
    required this.servingUnit,
    this.servingsPerContainer = 1,
    this.calories,
    this.protein,
    this.carbs,
    this.fat,
  }) {
    if (id.trim().isEmpty) {
      throw ArgumentError('Food needs an ID');
    }

    if (name.trim().isEmpty) {
      throw ArgumentError('Food needs a name');
    }

    if (type != 'packaged' && type != 'restaurant' && type != 'generic') {
      throw ArgumentError('Invalid food type');
    }

    if (servingSize <= 0 || !servingSize.isFinite) {
      throw ArgumentError('Invalid serving size');
    }

    if (servingUnit.trim().isEmpty) {
      throw ArgumentError('Food needs a serving unit');
    }

    if (servingsPerContainer <= 0 || !servingsPerContainer.isFinite) {
      throw ArgumentError('Invalid servings per container');
    }

    if (calories != null) {
      if (calories! < 0 || !calories!.isFinite) {
        throw ArgumentError('Invalid calories');
      }
    }

    if (protein != null) {
      if (protein! < 0 || !protein!.isFinite) {
        throw ArgumentError('Invalid protein');
      }
    }

    if (carbs != null) {
      if (carbs! < 0 || !carbs!.isFinite) {
        throw ArgumentError('Invalid carbs');
      }
    }

    if (fat != null) {
      if (fat! < 0 || !fat!.isFinite) {
        throw ArgumentError('Invalid fat');
      }
    }
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'type': type,
      'servingSize': servingSize,
      'servingUnit': servingUnit,
      'servingsPerContainer': servingsPerContainer,
      'calories': calories,
      'protein': protein,
      'carbs': carbs,
      'fat': fat,
    };
  }

  factory FoodRecord.fromMap(Map<String, dynamic> map) {
    return FoodRecord(
      id: map['id'] as String,
      name: map['name'] as String,
      type: map['type'] as String,
      servingSize: (map['servingSize'] as num).toDouble(),
      servingUnit: map['servingUnit'] as String,
      servingsPerContainer:
          (map['servingsPerContainer'] as num?)?.toDouble() ?? 1,
      calories: (map['calories'] as num?)?.toDouble(),
      protein: (map['protein'] as num?)?.toDouble(),
      carbs: (map['carbs'] as num?)?.toDouble(),
      fat: (map['fat'] as num?)?.toDouble(),
    );
  }
}
