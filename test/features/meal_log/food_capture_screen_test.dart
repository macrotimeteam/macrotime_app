import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/features/meal_log/presentation/food_capture_screen.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

class _TestPhotos extends FoodPhotoService {
  _TestPhotos({required this.estimateAvailable, PhotoEvidence? photo})
      : _photo = photo ??
            PhotoEvidence(const [], const ['meal', 'grilled chicken'],
                image: Uint8List(2));

  final bool estimateAvailable;
  final PhotoEvidence _photo;

  @override
  Future<PhotoEvidence?> capture({
    bool classify = false,
    ImageSource source = ImageSource.camera,
  }) async =>
      _photo;

  @override
  Future<FoodLogSelection?> estimate(
      PhotoEvidence evidence, String context) async {
    expect(evidence, same(_photo));
    if (!estimateAvailable)
      throw PlatformException(code: 'estimate_unavailable');
    return FoodLogSelection(
        FoodRecord(
          id: 'meal-photo',
          name: 'Grilled chicken plate',
          type: 'generic',
          servingSize: 1,
          servingUnit: 'serving',
          calories: 310,
          protein: 37,
          carbs: 14,
          fat: 12,
        ),
        servingLabel: '1 plate');
  }
}

void main() {
  Future<void> openPhoto(WidgetTester tester, FoodCaptureScreen screen) async {
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pump();
    await tester.tap(find.text('Describe'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choose from photo library'));
    await tester.pumpAndSettle();
  }

  testWidgets('Analyze photo saves the estimate without another tap',
      (tester) async {
    FoodLogSelection? saved;
    await openPhoto(
        tester,
        FoodCaptureScreen(
          photoService: _TestPhotos(estimateAvailable: true),
          onSaveEstimate: (selection) async => saved = selection,
        ));
    expect(saved, isNull);
    await tester.tap(find.text('Analyze photo'));
    await tester.pumpAndSettle();
    expect(saved?.food.name, 'Grilled chicken plate');
    expect(saved?.portion, '1 plate');
  });

  testWidgets('photo lookup works when the on-device model is unavailable',
      (tester) async {
    final queries = <String>[];
    await openPhoto(
        tester,
        FoodCaptureScreen(
          photoService: _TestPhotos(estimateAvailable: false),
          searchPublicFoods: (query) async {
            queries.add(query);
            return [
              {
                'code': '12345678',
                'product_name': 'Grilled chicken strips',
                'nutriments': {
                  'energy-kcal_100g': 150,
                  'proteins_100g': 29,
                  'fat_100g': 3,
                  'carbohydrates_100g': 1,
                },
              }
            ];
          },
        ));
    expect(queries, isEmpty);
    await tester.tap(find.text('Analyze photo'));
    await tester.pumpAndSettle();
    expect(queries, ['grilled chicken']);
    expect(find.text('Grilled chicken strips'), findsOneWidget);
    expect(find.text('Log estimate'), findsNothing);
  });

  testWidgets(
      'photo fallback searches printed matcha and excludes scene matches',
      (tester) async {
    final queries = <String>[];
    await openPhoto(
        tester,
        FoodCaptureScreen(
          photoService: _TestPhotos(
            estimateAvailable: false,
            photo: const PhotoEvidence([
              'Order Name: ORDER#39',
              'Lobby (ToGo)',
              '2:25 PM',
              'T-Hatcha Cr/Del',
              'Almond Milk',
              'No Whipped Cream',
            ], [
              'structure',
              'water bottle'
            ]),
          ),
          searchPublicFoods: (query) async {
            queries.add(query);
            return [
              for (final (code, name) in [
                ('1', 'Structured water'),
                ('2', 'Almond milk matcha latte')
              ])
                {
                  'code': code,
                  'product_name': name,
                  'nutriments': {
                    'energy-kcal_100g': 45,
                    'proteins_100g': 2,
                    'fat_100g': 1,
                    'carbohydrates_100g': 7,
                  },
                },
            ];
          },
        ));
    await tester.tap(find.text('Analyze photo'));
    await tester.pumpAndSettle();
    expect(queries, ['matcha almond milk']);
    expect(find.textContaining('No Whipped Cream'), findsOneWidget);
    expect(find.text('Almond milk matcha latte'), findsOneWidget);
    expect(find.text('Structured water'), findsNothing);
  });
}
