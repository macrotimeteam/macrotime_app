import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/services/photo_food_text.dart';
import 'package:macro_time/features/meal_log/services/gemini_meal_photo.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';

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

class PhotoProductIdentity {
  const PhotoProductIdentity(this.name, {this.brand, this.barcode});

  final String name;
  final String? brand;
  final String? barcode;

  String get query => [
        if (brand != null && !name.toLowerCase().contains(brand!.toLowerCase()))
          brand!,
        name,
      ].join(' ');

  static PhotoProductIdentity? fromGemini(Map<String, dynamic> response) {
    if (response['confidence'] != 'high' || response['kind'] != 'product') {
      return null;
    }
    String? field(String key) =>
        response[key] is String && (response[key] as String).trim().isNotEmpty
            ? (response[key] as String).trim()
            : null;
    final name = field('name');
    if (name == null) return null;
    final barcode = field('barcode');
    return PhotoProductIdentity(
      name,
      brand: field('brand'),
      barcode:
          barcode != null && RegExp(r'^(?:\d{8}|\d{12,14})$').hasMatch(barcode)
              ? barcode
              : null,
    );
  }
}

typedef FoodPhotoAnalysis = ({
  FoodLogSelection? estimate,
  PhotoProductIdentity? product,
});

class PhotoEvidence {
  const PhotoEvidence(this.lines, this.labels, {this.image, this.cloudPhoto});

  final List<String> lines;
  final List<String> labels;
  final Uint8List? image;
  final Uint8List? cloudPhoto;

  String? wholeFruitHint(String context) {
    if (context.trim().isNotEmpty) return wholeFruitName(context);
    return wholeFruitName(foodText.itemLine ?? photoFoodLabel(labels) ?? '');
  }

  PhotoFoodText get foodText => PhotoFoodText(lines);
  String get productQuery =>
      lines.where((line) => line.trim().length > 2).take(3).join(' ');
}

class FoodPhotoService {
  FoodPhotoService({ImagePicker? picker, GeminiMealPhoto? gemini})
      : _picker = picker ?? ImagePicker(),
        _gemini = gemini ?? GeminiMealPhoto();

  static const _channel = MethodChannel('macrotime/food_vision');
  final ImagePicker _picker;
  final GeminiMealPhoto _gemini;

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

  Future<PhotoEvidence> _inspect(Uint8List bytes,
      {required bool classify}) async {
    final result = await _channel.invokeMapMethod<String, dynamic>('inspect', {
      'photo': bytes,
      'classify': classify,
    });
    final values = result ?? const {};
    return PhotoEvidence(
      List<String>.from(values['lines'] ?? const []),
      List<String>.from(values['labels'] ?? const []),
      image: classify ? bytes : null,
      cloudPhoto: values['cloudPhoto'] as Uint8List?,
    );
  }

  Future<FoodLogSelection?> estimate(
    PhotoEvidence evidence,
    String context,
  ) async =>
      (await analyze(evidence, context)).estimate;

  Future<PhotoProductIdentity?> identifyProduct(PhotoEvidence evidence) async {
    final photo = evidence.cloudPhoto;
    if (photo == null) return null;
    return PhotoProductIdentity.fromGemini(
      await _gemini.analyze(
        photo,
        description: '',
        label: evidence.productQuery,
        modifiers: '',
      ),
    );
  }

  Future<FoodPhotoAnalysis> analyze(
    PhotoEvidence evidence,
    String context,
  ) async {
    final label = evidence.foodText;
    final visual = photoFoodLabel(evidence.labels);
    final described = PhotoFoodText([context]);
    final identity = context.isNotEmpty ? described : label;
    if (evidence.cloudPhoto case final cloudPhoto?) {
      try {
        final response = await _gemini.analyze(
          cloudPhoto,
          description: described.lines.firstOrNull ?? context,
          label: label.itemLine ?? '',
          modifiers: label.modifiers.join(', '),
        );
        final product = PhotoProductIdentity.fromGemini(response);
        if (product != null) return (estimate: null, product: product);
        if (response['confidence'] == 'high' && response['kind'] != 'product') {
          final result = _parseEstimate(response, evidence, context, identity);
          if (result != null) return (estimate: result, product: null);
        }
      } catch (_) {
        // Continue on device when Gemini or app attestation is unavailable.
      }
    }
    final estimate = await _channel.invokeMapMethod<String, dynamic>(
      'estimate',
      {
        'printedText': label.lines.join('\n'),
        'labelItem': label.itemLine ?? '',
        'customizations': label.modifiers.join(', '),
        'visualHints': visual ?? '',
        'context': described.lines.firstOrNull ?? context,
        if (evidence.image != null) 'photo': evidence.image,
      },
    );
    return (
      estimate: estimate == null
        ? null
          : _parseEstimate(estimate, evidence, context, identity),
      product: null,
    );
  }

  FoodLogSelection? _parseEstimate(
    Map<String, dynamic> estimate,
    PhotoEvidence evidence,
    String context,
    PhotoFoodText identity,
  ) {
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
    final wholeFruit = evidence.wholeFruitHint(context);
    if (name.isEmpty ||
        (wholeFruit != null && wholeFruitName(name) != wholeFruit) ||
        !identity.matchesName(name) ||
        identity.contradictsMilk(name) ||
        portion.isEmpty ||
        calories == null ||
        protein == null ||
        carbs == null ||
        fat == null ||
        (calories == 0 && protein + carbs + fat > 0)) {
      return null;
    }
    return FoodLogSelection(
      FoodRecord(
        id: 'meal-photo',
        name: context.isEmpty ? evidence.foodText.describeEstimate(name) : name,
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
        'Photo-based estimate. Adjust the portion or nutrients in Meal Log if needed.',
        calories,
        protein,
        carbs,
        fat,
      ),
    );
  }
}

/// Uses a typical portion for recognizable whole food or a plain coffee order
/// when the on-device model is unavailable or cannot provide a usable result.
Future<FoodLogSelection?> referencePhotoEstimate(
    PhotoEvidence evidence, String context) async {
  final label = evidence.foodText;
  final described = PhotoFoodText([context]);
  final item =
      described.itemLine ?? label.itemLine ?? photoFoodLabel(evidence.labels);
  if (item == null ||
      label.modifiers.isNotEmpty ||
      (context.trim().isNotEmpty && described.itemLine == null)) {
    return null;
  }

  final fruit = evidence.wholeFruitHint(context);
  final serving = fruit != null
      ? await _wholeFruitPortion(fruit)
      : _plainIcedAmericano.hasMatch(item.toLowerCase()) &&
              !_coffeeAddIn.hasMatch(item.toLowerCase()) &&
              !label.lines
                  .any((line) => _coffeeAddIn.hasMatch(line.toLowerCase()))
          ? _icedAmericanoPortion(item, label.itemLine)
          : null;
  if (serving == null) return null;
  final (name, portion, calories, protein, carbs, fat) = serving;

  return FoodLogSelection(
    FoodRecord(
      id: 'meal-photo-reference',
      name: name,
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
    reviewNote: 'Estimated from a typical serving.',
  );
}

Future<(String, String, double, double, double, double)?> _wholeFruitPortion(
    String name) async {
  final catalog = await FoodDataCentral.load();
  final grams = catalog.wholeFruitGrams[name];
  final food = catalog.foods
      .where((food) => food.name.toLowerCase() == name)
      .firstOrNull;
  if (grams == null || food == null) return null;
  double scale(double value, int places) =>
      double.parse((value * grams / food.servingSize).toStringAsFixed(places));
  return (
    food.name,
    '1 fruit (about ${grams.round()} g)',
    scale(food.calories!, 0),
    scale(food.protein!, 1),
    scale(food.carbs!, 1),
    scale(food.fat!, 1)
  );
}

final _plainIcedAmericano = RegExp(
    r'^(?:(?:venti|grande|tall) )?(?:plain )?iced americano(?: (?:venti|grande|tall))?(?: from [a-z -]+)?$');
final _coffeeSize = RegExp(r'\b(?:venti|grande|tall)\b', caseSensitive: false);
final _coffeeAddIn =
    RegExp(r'\b(?:with|extra|add|milk|cream|syrup|sugar|shots?)\b');

(String, String, double, double, double, double) _icedAmericanoPortion(
    String order, String? label) {
  final size =
      (_coffeeSize.firstMatch(order) ?? _coffeeSize.firstMatch(label ?? ''))
          ?.group(0)
          ?.toLowerCase();
  // Based on Starbucks' standard iced Americano cup sizes and published
  // 16 fl oz nutrition. Values are approximate for other coffee shops.
  return switch (size) {
    'venti' => ('Iced Americano', '1 venti cup (about 24 fl oz)', 20, 1, 3, 0),
    'tall' => (
        'Iced Americano',
        '1 tall cup (about 12 fl oz)',
        10,
        0.7,
        1.3,
        0
      ),
    _ => ('Iced Americano', '1 cup (about 16 fl oz)', 15, 1, 2, 0),
  };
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
