import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
import 'package:macro_time/features/profile/presentation/barcode_scanner_screen.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/features/meal_log/presentation/food_capture_screen.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/meal_log/services/gemini_meal_photo.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';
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
  Future<FoodPhotoAnalysis> analyze(
      PhotoEvidence evidence, String context) async {
    expect(evidence, same(_photo));
    if (!estimateAvailable) {
      throw PlatformException(code: 'estimate_unavailable');
    }
    return (
      product: null,
      estimate: FoodLogSelection(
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
        servingLabel: '1 plate',
      ),
    );
  }
}

class _ProductPhotos extends FoodPhotoService {
  @override
  Future<PhotoEvidence?> capture({
    bool classify = false,
    ImageSource source = ImageSource.camera,
  }) async =>
      const PhotoEvidence(['Example brand', 'Vanilla yogurt'], []);

  @override
  Future<FoodPhotoAnalysis> analyze(PhotoEvidence evidence, String context) async =>
      (estimate: null, product: const PhotoProductIdentity('Vanilla yogurt',
          brand: 'Example brand'));
}

class _GeminiReply extends GeminiMealPhoto {
  @override
  Future<Map<String, dynamic>> analyze(
    Uint8List photo, {
    required String description,
    required String label,
    required String modifiers,
  }) async =>
      {
        'confidence': 'high',
        'name': 'Apple pie, apple',
        'portion': '1 slice',
        'calories': 220,
        'protein': 2,
        'carbs': 32,
        'fat': 9,
      };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await FoodDataCentral.load();
  });

  test('Gemini cannot turn an intact apple into apple pie', () async {
    const channel = MethodChannel('macrotime/food_vision');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final estimateCalls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      estimateCalls.add(call.method);
      return {
        'name': 'Apple',
        'portion': '1 fruit',
        'calories': 95,
        'protein': .5,
        'carbs': 25,
        'fat': .3,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = FoodPhotoService(gemini: _GeminiReply());
    final estimate = await service.estimate(
        PhotoEvidence(const [], const ['food', 'fruit', 'apple'],
            cloudPhoto: Uint8List(1)),
        '');

    expect(estimateCalls, ['estimate']);
    expect(estimate?.food.name, 'Apple');
  });

  Future<void> openPhoto(WidgetTester tester, FoodCaptureScreen screen) async {
    await tester.pumpWidget(MaterialApp(
        home: screen.embeddedOnSelected == null
            ? screen
            : Scaffold(body: screen)));
    await tester.pump();
    await tester.tap(find.text('Describe'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choose from photo library'));
    await tester.pumpAndSettle();
  }

  testWidgets('a package photo shows a catalog match for review', (tester) async {
    FoodLogSelection? selected;
    await openPhoto(
        tester,
        FoodCaptureScreen(
          photoService: _ProductPhotos(),
          embeddedOnSelected: (food) async => selected = food,
          searchPublicFoods: (query) async {
            expect(query, 'Example brand Vanilla yogurt');
            return [
              {
                'code': '3017624010701',
                'product_name': 'Vanilla yogurt',
                'brands': 'Example brand',
                'nutriments': {
                  'energy-kcal_100g': 125,
                  'proteins_100g': 10,
                  'carbohydrates_100g': 15,
                  'fat_100g': 3,
                },
              }
            ];
          },
        ));
    await tester.tap(find.text('Analyze photo'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    final product = find.widgetWithText(ListTile, 'Vanilla yogurt');
    await tester.ensureVisible(product);
    await tester.tap(product);
    await tester.pumpAndSettle();
    expect(selected?.food.calories, 125);
  });

  testWidgets('active meal planning removes the barcode entry controls',
      (tester) async {
    final planning = ValueNotifier(false);
    addTearDown(planning.dispose);
    await tester.pumpWidget(MealPlanningActivity(
      planning: planning,
      child: const MaterialApp(home: BarcodeScannerScreen(useCamera: false)),
    ));
    expect(find.byTooltip('Enter barcode'), findsOneWidget);
    planning.value = true;
    await tester.pump();
    expect(find.byTooltip('Enter barcode'), findsNothing);
    expect(find.text(MealPlanningActivity.scansPaused), findsOneWidget);
    planning.value = false;
    await tester.pump();
    expect(find.byTooltip('Enter barcode'), findsOneWidget);
  });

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

  testWidgets('photo lookup auto-saves when the on-device model is unavailable',
      (tester) async {
    final queries = <String>[];
    final saved = <FoodLogSelection>[];
    await openPhoto(
        tester,
        FoodCaptureScreen(
          photoService: _TestPhotos(estimateAvailable: false),
          onSaveEstimate: (selection) async => saved.add(selection),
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
    expect(saved.single.food.name, 'Grilled chicken strips');
    expect(saved.single.food.calories, 150);
    expect(saved.single.food.source, 'meal_photo_estimate');
    expect(find.text('Grilled chicken strips'), findsNothing);
  });

  testWidgets('photo fallback auto-logs the printed matcha and customizations',
      (tester) async {
    final queries = <String>[];
    final saved = <FoodLogSelection>[];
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
          onSaveEstimate: (selection) async => saved.add(selection),
          searchPublicFoods: (query) async {
            queries.add(query);
            return [
              for (final (code, name, calories) in [
                ('1', 'Structured water', 0),
                ('2', 'Oat milk matcha latte', 63),
                ('3', 'Matcha', 83),
                ('4', 'Almond milk matcha latte', 45),
              ])
                {
                  'code': code,
                  'product_name': name,
                  'nutriments': {
                    'energy-kcal_100g': calories,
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
    expect(saved.single.food.name, 'Matcha · Almond Milk · No Whipped Cream');
    expect(saved.single.food.calories, 45);
    expect(find.textContaining('Similar products'), findsNothing);
    expect(find.text('Almond milk matcha latte'), findsNothing);
  });

  testWidgets('a whole apple uses USDA nutrition without looking up apple pie',
      (tester) async {
    final entries = <FoodLogSelection>[];
    final queries = <String>[];
    await openPhoto(
        tester,
        FoodCaptureScreen(
          photoService: _TestPhotos(
              estimateAvailable: false,
              photo: const PhotoEvidence([], ['food', 'fruit', 'apple'])),
          onSaveEstimate: (selection) async => entries.add(selection),
          searchPublicFoods: (query) async {
            queries.add(query);
            return [];
          },
        ));
    await tester.tap(find.text('Analyze photo'));
    await tester.pumpAndSettle();
    expect(entries.single.food.name, 'Apple');
    expect(entries.single.portion, '1 fruit (about 182 g)');
    expect(queries, isEmpty);
  });

  testWidgets('a persimmon photo uses the visible fruit as one portion',
      (tester) async {
    final saved = <FoodLogSelection>[];
    await openPhoto(
      tester,
      FoodCaptureScreen(
        photoService: _TestPhotos(
          estimateAvailable: false,
          photo: const PhotoEvidence([], [
            'food',
            'fruit',
            'persimmon',
            'structure',
            'furniture',
            'cabinet',
          ]),
        ),
        onSaveEstimate: (selection) async => saved.add(selection),
        searchPublicFoods: (_) async => throw StateError('Lookup not needed'),
      ),
    );
    await tester.tap(find.text('Analyze photo'));
    await tester.pumpAndSettle();
    expect(saved.single.food.name, 'Persimmon');
    expect(saved.single.portion, '1 fruit (about 168 g)');
    expect(saved.single.food.calories, 118);
  });

  for (final (description, lines) in [
    ('', ['Order Name: ORDERE', 'Lobby (ToGo)', '2:24 PM', 'V-Iced American']),
    ('Ived Americano Venti from Havana Savannah', <String>[]),
  ]) {
    final source = description.isEmpty ? 'the cup sticker' : 'the description';
    testWidgets('identifies a venti iced Americano from $source',
        (tester) async {
      final saved = <FoodLogSelection>[];
      await openPhoto(
        tester,
        FoodCaptureScreen(
          photoService: _TestPhotos(
            estimateAvailable: false,
            photo: PhotoEvidence(
              lines,
              const [
                'structure',
                'wood_processed',
                'liquid',
                'frozen',
                'ice',
                'water',
              ],
            ),
          ),
          onSaveEstimate: (selection) async => saved.add(selection),
          searchPublicFoods: (_) async => throw StateError('Lookup not needed'),
        ),
      );
      if (description.isNotEmpty) {
        await tester.enterText(find.byType(TextField), description);
      }

      await tester.tap(find.text('Analyze photo'));
      await tester.pumpAndSettle();
      expect(saved.single.food.name, 'Iced Americano');
      expect(saved.single.portion, '1 venti cup (about 24 fl oz)');
      expect(saved.single.food.source, 'meal_photo_estimate');
    });
  }

  testWidgets('an unrelated match leaves the meal log unchanged',
      (tester) async {
    final saved = <FoodLogSelection>[];
    await openPhoto(
        tester,
        FoodCaptureScreen(
          photoService: _TestPhotos(estimateAvailable: false),
          onSaveEstimate: (selection) async => saved.add(selection),
          searchPublicFoods: (_) async => [
            {
              'code': '12345678',
              'product_name': 'Structured water',
              'nutriments': {
                'energy-kcal_100g': 150,
                'proteins_100g': 29,
                'fat_100g': 3,
                'carbohydrates_100g': 1,
              },
            }
          ],
        ));
    await tester.tap(find.text('Analyze photo'));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(find.textContaining('Could not estimate nutrition'), findsOneWidget);
  });
}
