import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/services/photo_food_text.dart';

class FoodLogSelection {
  const FoodLogSelection(this.food, {this.servingLabel, this.reviewNote});

  final FoodRecord food;
  final String? servingLabel;
  final String? reviewNote;

  String get portion =>
      servingLabel ?? '${food.servingSize} ${food.servingUnit}';

  NutritionValues? get nutrition {
    final calories = food.calories;
    final protein = food.protein;
    final carbs = food.carbs;
    final fat = food.fat;
    if (calories == null || protein == null || carbs == null || fat == null) {
      return null;
    }
    return NutritionValues(
        calories: calories, protein: protein, carbs: carbs, fat: fat);
  }
}

class PhotoEvidence {
  const PhotoEvidence(this.lines, this.labels, {this.image, this.spanCm});

  final List<String> lines;
  final List<String> labels;
  final Uint8List? image;
  final double? spanCm;

  PhotoFoodText get foodText => PhotoFoodText(lines);
  String get productQuery =>
      lines.where((line) => line.trim().length > 2).take(3).join(' ');
}

class FoodPhotoService {
  FoodPhotoService({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  static const _channel = MethodChannel('macrotime/food_vision');
  final ImagePicker _picker;

  Future<PhotoEvidence?> capture({
    bool classify = false,
    ImageSource source = ImageSource.camera,
  }) async {
    final image = await _picker.pickImage(
      source: source,
      maxWidth: classify ? 3000 : 1800,
      maxHeight: classify ? 3200 : 2200,
      imageQuality: classify ? 95 : 90,
    );
    if (image == null) return null;
    return inspect(image, classify: classify);
  }

  Future<PhotoEvidence> inspect(XFile image, {bool classify = false}) async {
    return _inspect(await image.readAsBytes(), classify: classify);
  }

  Future<bool> supportsMeasurement() async {
    try {
      return await _channel.invokeMethod<bool>('supportsMeasurement') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<PhotoEvidence?> measure() async {
    final result =
        await _channel.invokeMapMethod<String, dynamic>('measureMeal');
    if (result == null) return null;
    final photo = result['photo'];
    final span = result['spanCm'];
    if (photo is! Uint8List || span is! num || !span.isFinite || span <= 0) {
      throw const FormatException('Invalid food measurement.');
    }
    return _inspect(photo, classify: true, spanCm: span.toDouble());
  }

  Future<PhotoEvidence> _inspect(Uint8List bytes,
      {required bool classify, double? spanCm}) async {
    final result = await _channel.invokeMapMethod<String, dynamic>('inspect', {
      'photo': bytes,
      'classify': classify,
    });
    final values = result ?? const {};
    return PhotoEvidence(
      List<String>.from(values['lines'] ?? const []),
      List<String>.from(values['labels'] ?? const []),
      image: classify ? bytes : null,
      spanCm: spanCm,
    );
  }

  Future<FoodLogSelection?> estimate(
      PhotoEvidence evidence, String context) async {
    final label = evidence.foodText;
    final estimate = await _channel.invokeMapMethod<String, dynamic>(
      'estimate',
      {
        'printedText': label.lines.join('\n'),
        'labelItem': label.itemLine ?? '',
        'customizations': label.modifiers.join(', '),
        'visualHints': photoFoodLabel(evidence.labels) ?? '',
        'context': context,
        if (evidence.spanCm != null) 'spanCm': evidence.spanCm,
        if (evidence.image != null) 'photo': evidence.image,
      },
    );
    if (estimate == null) return null;
    String readText(String key) => (estimate[key] as String? ?? '').trim();
    double? readNumber(String key) {
      final value = estimate[key];
      return value is num && value.isFinite && value >= 0
          ? value.toDouble()
          : null;
    }

    final name = readText('name');
    final portion = readText('portion');
    final calories = readNumber('calories');
    final protein = readNumber('protein');
    final carbs = readNumber('carbs');
    final fat = readNumber('fat');
    if (name.isEmpty ||
        (context.isEmpty &&
            (!label.matchesName(name) || label.contradictsMilk(name))) ||
        portion.isEmpty ||
        calories == null ||
        protein == null ||
        carbs == null ||
        fat == null ||
        calories <= 0) {
      return null;
    }
    return FoodLogSelection(
      FoodRecord(
        id: 'meal-photo',
        name: context.isEmpty ? label.describeEstimate(name) : name,
        type: 'generic',
        servingSize: 1,
        servingUnit: 'serving',
        calories: calories,
        protein: protein,
        carbs: carbs,
        fat: fat,
        source: 'meal_photo_estimate',
        verificationStatus: 'needsReview',
      ),
      servingLabel: portion,
      reviewNote: nutritionReviewNote(
        'AI estimate from the photo and your description. Check the meal, portion and numbers before saving.',
        calories,
        protein,
        carbs,
        fat,
      ),
    );
  }
}

String nutritionReviewNote(
  String source,
  double? calories,
  double? protein,
  double? carbs,
  double? fat,
) {
  if (calories == null || protein == null || carbs == null || fat == null) {
    return '$source Unread values are blank. Fill them only if you can verify them.';
  }
  final macroCalories = 4 * (protein + carbs) + 9 * fat;
  final deviation = (macroCalories - calories).abs();
  if (deviation > 35 && deviation > calories * .3) {
    return '$source Calories and macros differ substantially. Check the serving size and label.';
  }
  return source;
}

FoodLogSelection? readNutritionLabel({
  required List<String> lines,
  required String name,
  String? barcode,
}) {
  if (name.trim().isEmpty) return null;
  final label = lines.join('\n');
  double? read(String nutrient, {required bool grams}) {
    final unit = grams ? r'\s*g\b' : r'\b';
    final match = RegExp(
      '(?:^|\\n)\\s*$nutrient\\s*:?\\s*(\\d+(?:[.,]\\d+)?)$unit',
      caseSensitive: false,
    ).firstMatch(label);
    return double.tryParse((match?.group(1) ?? '').replaceAll(',', '.'));
  }

  final calories = read('calories', grams: false);
  final protein = read('protein', grams: true);
  final carbs = read(r'(?:total\s+)?carbohydrate(?:s)?', grams: true);
  final fat = read(r'(?:total\s+)?fat', grams: true);
  if ([calories, protein, carbs, fat].every((value) => value == null))
    return null;
  final serving = RegExp(
    r'(?:^|\n)\s*serving size\s*:?\s*([^\n]+)',
    caseSensitive: false,
  ).firstMatch(label)?.group(1)?.trim();

  return FoodLogSelection(
    FoodRecord(
      id: 'label-photo',
      name: name.trim(),
      type: 'packaged',
      barcode: barcode,
      servingSize: 1,
      servingUnit: 'serving',
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
      source: 'label_photo',
      verificationStatus: 'needsReview',
    ),
    servingLabel: serving ?? '',
    reviewNote: nutritionReviewNote(
      'Read from your photo. Compare the portion and nutrients with the printed label.',
      calories,
      protein,
      carbs,
      fat,
    ),
  );
}
