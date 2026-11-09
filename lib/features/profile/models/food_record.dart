class FoodRecord {
  final String id;
  final String name;
  final String type;

  final String? brand;
  final String? barcode;
  final List<String> ingredients;
  final List<String> allergens;
  final String source;
  final String verificationStatus;

  final String? preparationState;
  final bool? skinOn;
  final bool? boneIn;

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
    this.brand,
    this.barcode,
    this.ingredients = const [],
    this.allergens = const [],
    this.source = 'manual',
    this.verificationStatus = 'unverified',
    this.preparationState,
    this.skinOn,
    this.boneIn,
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

    if (calories != null && (calories! < 0 || !calories!.isFinite)) {
      throw ArgumentError('Invalid calories');
    }

    if (protein != null && (protein! < 0 || !protein!.isFinite)) {
      throw ArgumentError('Invalid protein');
    }

    if (carbs != null && (carbs! < 0 || !carbs!.isFinite)) {
      throw ArgumentError('Invalid carbs');
    }

    if (fat != null && (fat! < 0 || !fat!.isFinite)) {
      throw ArgumentError('Invalid fat');
    }

    if (brand != null && brand!.trim().isEmpty) {
      throw ArgumentError('Invalid brand');
    }

    if (barcode != null && barcode!.trim().isEmpty) {
      throw ArgumentError('Invalid barcode');
    }

    if (source.trim().isEmpty) {
      throw ArgumentError('Food needs a source');
    }

    if (verificationStatus != 'unverified' &&
        verificationStatus != 'verified' &&
        verificationStatus != 'needsReview') {
      throw ArgumentError('Invalid verification status');
    }

    if (preparationState != null &&
        preparationState != 'raw' &&
        preparationState != 'cooked') {
      throw ArgumentError('Invalid preparation state');
    }
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'type': type,
      'brand': brand,
      'barcode': barcode,
      'ingredients': ingredients,
      'allergens': allergens,
      'source': source,
      'verificationStatus': verificationStatus,
      'preparationState': preparationState,
      'skinOn': skinOn,
      'boneIn': boneIn,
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
      brand: map['brand'] as String?,
      barcode: map['barcode'] as String?,
      ingredients: List<String>.from(
        map['ingredients'] as List? ?? [],
      ),
      allergens: List<String>.from(
        map['allergens'] as List? ?? [],
      ),
      source: map['source'] as String? ?? 'manual',
      verificationStatus: map['verificationStatus'] as String? ?? 'unverified',
      preparationState: map['preparationState'] as String?,
      skinOn: map['skinOn'] as bool?,
      boneIn: map['boneIn'] as bool?,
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
