import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/core/widgets/food_icon.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/services/coach_meal_log.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/models/serving_unit.dart';
import 'package:macro_time/features/meal_log/presentation/meal_log_screen.dart';
import 'package:macro_time/features/meal_log/presentation/batch_meal_log_screen.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';
import 'package:macro_time/features/meal_log/repositories/memory_meal_log_storage.dart';
import 'package:macro_time/features/meal_log/services/meal_entry_id.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';
import '../../support/meal_log_directory.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _ControlledStorage implements MealLogStorage {
  final memory = MemoryMealLogStorage();
  Completer<void>? wait;
  bool failRead = false;
  bool failWrite = false;
  String? lastAttempt;
  @override
  String get key => memory.key;
  @override
  Future<String?> read() async {
    if (wait != null) await wait!.future;
    if (failRead) {
      throw const MealLogStorageException('Read failed. Please retry.');
    }
    return memory.read();
  }

  @override
  Future<void> write(String value) async {
    lastAttempt = value;
    if (failWrite) throw const MealLogStorageException('Save failed.');
    await memory.write(value);
  }
}

class _GalleryPhoto extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async =>
      XFile.fromData(Uint8List.fromList([1]));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await FoodDataCentral.load();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final day = DateTime(2026, 10, 11);
  MealEntry entry(String id) => MealEntry(
      id: id,
      date: day,
      category: MealCategory.breakfast,
      foodName: 'Oats',
      servingLabel: 'cup',
      servings: 1,
      nutritionPerServing:
          NutritionValues(calories: 100, protein: 5, carbs: 15, fat: 2));

  Future<void> show(WidgetTester tester, MealLogRepository repository) async {
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
            body: MealLogScreen(repository: repository, initialDate: day))));
    await tester.pumpAndSettle();
  }

  Finder scrollable() {
    final mealLists = find.byWidgetPredicate(
      (widget) =>
          widget.key == const ValueKey('meal-timeline') ||
          widget.key == const ValueKey('meal-categories'),
    );
    final mainList =
        find.descendant(of: mealLists, matching: find.byType(Scrollable));
    return mainList.evaluate().isEmpty
        ? find.byType(Scrollable).first
        : mainList.first;
  }

  Future<void> scroll(WidgetTester tester, Finder finder, double delta) async {
    /// Text fields have their own scrollables; move the outer list instead.
    await tester.scrollUntilVisible(finder, delta, scrollable: scrollable());
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    // Check whether the requested widget is currently built.
    if (finder.evaluate().isEmpty) {
      // Scroll the main list until the widget becomes available.
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: scrollable(),
      );
    }

    // Make sure the widget is visible before tapping.
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();

    // Tap the widget and wait for the screen to update.
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder addAt(int hour) => find.byKey(ValueKey('meal-add-$hour'));

  Future<void> foodAction(WidgetTester tester, String action,
      {String? entryId}) async {
    final options = find.byTooltip('Food options');
    await tap(
        tester,
        entryId == null
            ? options.first
            : find.descendant(
                of: find.byKey(ValueKey(entryId)), matching: options));
    await tap(tester, find.text(action));
  }

  Future<void> openManual(WidgetTester tester) async {
    await tap(tester, find.byTooltip('Other ways to add food'));
    await tap(tester, find.text('Enter manually'));
  }

  Future<void> fill(WidgetTester tester) async {
    final values = ['Rice', 'cup', '2', '100', '5', '15', '2'];
    for (var i = 0; i < values.length; i++) {
      final field = find.byKey(ValueKey('meal-field-$i'));
      await scroll(tester, field, 200);
      await tester.enterText(field, values[i]);
    }
    // Scroll down to the Save meal button after filling the fields.
    await scroll(tester, find.text('Save meal'), 200);
  }

  testWidgets('Quick Add opens Search and saves the current hour and minute',
      (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await show(tester, repository);

    final before = TimeOfDay.now();
    await tap(tester, find.byTooltip('Quick add food'));
    final after = TimeOfDay.now();
    expect(find.widgetWithText(AppBar, 'Quick Add'), findsOneWidget);
    expect(find.text('Food name or brand'), findsOneWidget);
    expect(find.text('Known nutrition'), findsNothing);

    await tap(tester, find.widgetWithText(TextButton, 'Quick Add'));
    await tester.enterText(find.widgetWithText(TextField, 'Energy'), '90');
    await tap(tester, find.text('Review entry'));
    await scroll(tester, find.text('Save meal'), 200);
    await tap(tester, find.text('Save meal'));

    final entry = (await repository.loadForDate(day)).single;
    expect(TimeOfDay(hour: entry.hour!, minute: entry.minute!),
        anyOf(before, after));
    expect(entry.nutritionPerServing.calories, 90);
  });

  testWidgets('batch logging saves two meals together', (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await show(tester, repository);

    await tap(tester, find.byTooltip('Quick add food'));
    await tap(tester, find.byTooltip('Other ways to add food'));
    await tap(tester, find.text('Log Multiple Meals'));
    expect(find.byType(BatchMealLogScreen), findsOneWidget);
    expect(find.text('Add another meal', skipOffstage: false), findsOneWidget);

    for (final food in ['Oats', 'Banana']) {
      await tester.ensureVisible(find.text('Add another meal'));
      await tester.tap(find.text('Add another meal'));
      await tester.pumpAndSettle();

      final values = [food, 'cup', '1', '100', '5', '15', '2'];

      for (var i = 0; i < values.length; i++) {
        final field = find.byKey(ValueKey('meal-field-$i'));
        await scroll(tester, field, 200);
        await tester.enterText(field, values[i]);
      }

      await scroll(tester, find.text('Add meal'), 200);

      await tap(tester, find.text('Save meal'));
      expect(find.text(food), findsOneWidget);
    }

    expect(await repository.loadForDate(day), isEmpty);

    await tap(tester, find.text('Save all meals'));

    final saved = await repository.loadForDate(day);
    expect(saved.length, 2);
    expect(saved.map((meal) => meal.foodName).toSet(), {'Oats', 'Banana'});
  });
  testWidgets('empty log shows hourly add controls and daily targets',
      (tester) async {
    await show(tester, MealLogRepository(MemoryMealLogStorage()));
    expect(find.text('0/2200'), findsOneWidget);
    expect(addAt(7), findsOneWidget);
    expect(addAt(8), findsOneWidget);
  });

  testWidgets(
      'searching USDA foods prefills nutrition and saves to the selected hour',
      (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await show(tester, repository);
    await tap(tester, addAt(7));
    await tester.enterText(find.byType(TextField), 'salmon');
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(find.text('Chicken Breast'), findsNothing);
    final salmonResult = find.widgetWithText(ListTile, 'Salmon (Wild, Cooked)');
    expect(
        tester
            .widget<FoodIcon>(find.descendant(
                of: salmonResult, matching: find.byType(FoodIcon)))
            .kind,
        FoodIconKind.fish);
    await tap(tester, find.text('Salmon (Wild, Cooked)'));
    expect(find.text('Impact on daily targets'), findsOneWidget);
    expect(find.byKey(const ValueKey('meal-field-0')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('meal-field-2')), '2');
    await tester.pump();
    expect(find.text('364'), findsOneWidget);
    expect(find.text('17%'), findsOneWidget);
    await tap(tester, find.text('Meal details'));
    expect(find.text('Nutrition Facts'), findsOneWidget);
    expect(find.text('Serving size 100 g'), findsOneWidget);
    expect(find.text('182'), findsOneWidget);
    expect(find.text('Dietary Fiber —'), findsOneWidget);
    expect(find.text('Sodium —'), findsOneWidget);
    final sodiumRow = find
        .ancestor(of: find.text('Sodium —'), matching: find.byType(Row))
        .first;
    expect(find.descendant(of: sodiumRow, matching: find.text('—')),
        findsOneWidget);
    expect(find.textContaining('†'), findsNothing);
    expect(find.text('17% of your goal'), findsOneWidget);
    await tap(tester, find.text('Edit details'));
    final unit = find.byKey(const ValueKey('meal-serving-unit'));
    final size = find.byKey(const ValueKey('meal-field-1'));
    await tap(tester, unit);
    expect(find.text('Custom label'), findsNothing);
    await tap(tester, find.text('Cups').last);
    expect(tester.widget<TextFormField>(size).controller!.text, isEmpty);
    await tester.ensureVisible(size);
    await tester.enterText(size, '0.75');
    await tester.pumpAndSettle();
    expect(find.text('Each: 0.75 cups'), findsOneWidget);
    await tap(tester, unit);
    await tap(tester, find.text('Pounds (lb)').last);
    expect(find.text('Each: 0.22 lb'), findsOneWidget);
    await tap(tester, unit);
    await tap(tester, find.text('Ounces (oz)').last);
    expect(tester.widget<TextFormField>(size).controller!.text, '3.527');
    expect(find.text('Each: 3.527 oz'), findsOneWidget);
    final fatField = find.byKey(const ValueKey('meal-field-6'));
    await tester.ensureVisible(fatField);
    await tester.enterText(fatField, '10');
    await tap(tester, find.text('View nutrition facts'));
    expect(find.text('Total Fat 10 g'), findsOneWidget);
    expect(find.text('Serving size 3.527 oz'), findsOneWidget);
    await tap(tester, find.text('Save meal'));
    final saved = (await repository.loadForDate(day)).single;
    expect(
        tester
            .widget<FoodIcon>(find.descendant(
                of: find.byKey(ValueKey(saved.id)),
                matching: find.byType(FoodIcon)))
            .kind,
        FoodIconKind.fish);
    expect(saved.foodName, 'Salmon (Wild, Cooked)');
    expect(saved.hour, 7);
    expect(saved.servings, 2);
    expect(saved.servingLabel, '3.527 oz');
    expect(saved.servingUnit, ServingUnit.ounces);
    expect(saved.nutritionPerServing.calories, 182);
    expect(saved.nutritionPerServing.fat, 10);
  });

  testWidgets('USDA cup and item weights convert and survive editing',
      (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await show(tester, repository);
    await tap(tester, addAt(7));
    await tap(tester, find.text('Chicken Breast'));
    await tap(tester, find.text('Meal details'));
    await tap(tester, find.text('Edit details'));
    final unit = find.byKey(const ValueKey('meal-serving-unit'));
    Future<void> choose(String label) async {
      await tap(tester, unit);
      await tap(tester, find.text(label).last);
    }

    await choose('Items');
    expect(find.text('Each: 0.581 items'), findsOneWidget);
    expect(find.text('1 item (boneless, skinless breast) ≈ 172 g'),
        findsOneWidget);
    await choose('Cups');
    expect(find.text('Each: 0.714 cups'), findsOneWidget);
    expect(find.text('1 cup (chopped or diced) ≈ 140 g'), findsOneWidget);
    await tap(tester, find.text('Save meal'));

    final saved = (await repository.loadForDate(day)).single;
    expect(saved.servingUnit, ServingUnit.cups);
    expect(saved.servingGrams, 100);
    expect(saved.referenceFoodId, 'fdc_171477');
    expect(saved.nutritionPerServing.calories, 165);
    await foodAction(tester, 'Edit', entryId: saved.id);
    await tap(tester, find.text('Meal details'));
    await tap(tester, find.text('Edit details'));
    await choose('Grams (g)');
    expect(find.text('Each: 100 g'), findsOneWidget);
    await tap(tester, find.text('Save meal'));
    expect((await repository.loadForDate(day)).single.servingLabel, '100 g');
  });

  testWidgets('week follows the finger and snaps before updating the date',
      (tester) async {
    await show(tester, MealLogRepository(MemoryMealLogStorage()));
    final week = find.byKey(const ValueKey('meal-week'));
    final timeline = find.byKey(const ValueKey('meal-timeline'));
    final dateButton = find.byKey(const ValueKey('meal-date'));
    final localizations = MaterialLocalizations.of(tester.element(dateButton));
    final center = tester.getCenter(week);
    final width = tester.getSize(week).width;
    final chip = find.byKey(ValueKey(day));
    final originalX = tester.getCenter(chip).dx;
    final shortSwipe = await tester.startGesture(center);
    await shortSwipe.moveBy(Offset(-width * .05, 0));
    await shortSwipe.moveBy(Offset(-width * .15, 0));
    await tester.pump();
    expect(tester.getCenter(chip).dx, lessThan(originalX));
    expect(find.text(localizations.formatMediumDate(day)), findsOneWidget);
    await shortSwipe.up();
    await tester.pumpAndSettle();
    expect(tester.getCenter(chip).dx, closeTo(originalX, 1));
    expect(find.text(localizations.formatMediumDate(day)), findsOneWidget);

    await tester.drag(week, Offset(-width * .7, 0));
    await tester.pumpAndSettle();
    expect(find.text(localizations.formatMediumDate(DateTime(2026, 10, 18))),
        findsOneWidget);
    await tester.drag(week, Offset(width * .7, 0));
    await tester.pumpAndSettle();
    expect(find.text(localizations.formatMediumDate(day)), findsOneWidget);
    final expandedTop = tester.getTopLeft(week).dy;
    await tester.drag(timeline, const Offset(0, -300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(week, findsOneWidget);
    expect(tester.getTopLeft(week).dy, lessThan(expandedTop));
    await tester.pumpAndSettle();
    expect(week, findsNothing);
    expect(find.text('Meal log').hitTestable(), findsOneWidget);
    expect(dateButton.hitTestable(), findsOneWidget);
    expect(find.text('0/2200').hitTestable(), findsOneWidget);
    await tester.drag(timeline, const Offset(0, 900));
    await tester.pumpAndSettle();
    expect(week, findsOneWidget);
  });

  testWidgets('date labels change without moving the arrows', (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await tester.pumpWidget(MaterialApp(
      home: MealLogScreen(repository: repository, initialDate: DateTime.now()),
    ));
    await tester.pumpAndSettle();
    final previous = find.byTooltip('Previous day');
    final next = find.byTooltip('Next day');
    final previousPosition = tester.getCenter(previous);
    final nextPosition = tester.getCenter(next);

    expect(find.text('Today'), findsOneWidget);
    await tester.tap(previous);
    await tester.pumpAndSettle();
    expect(find.text('Yesterday'), findsOneWidget);
    expect(tester.getCenter(previous), previousPosition);
    expect(tester.getCenter(next), nextPosition);

    await tester.tap(next);
    await tester.pumpAndSettle();
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('Tomorrow'), findsOneWidget);
    expect(tester.getCenter(previous), previousPosition);
    expect(tester.getCenter(next), nextPosition);
  });

  testWidgets('analyzing a photo logs it and reveals the new meal entry',
      (tester) async {
    final previousPicker = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _GalleryPhoto();
    addTearDown(() => ImagePickerPlatform.instance = previousPicker);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('macrotime/food_vision');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'inspect' => {
            'lines': ['Iced matcha', 'Almond Milk']
          },
        'estimate' => {
            'name': 'Iced matcha',
            'portion': '1 cup',
            'calories': 120,
            'protein': 2,
            'carbs': 18,
            'fat': 4,
          },
        _ => throw MissingPluginException(),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final repository = MealLogRepository(MemoryMealLogStorage());
    await show(tester, repository);
    await scroll(tester, addAt(19), 240);
    await tap(tester, addAt(19));
    await tester.tap(find.text('AI Photo'));
    await tester.pump();
    expect(find.byTooltip('Measure portion'), findsNothing);
    await tester.tap(find.text('Describe'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choose from photo library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Analyze photo'));
    await tester.pumpAndSettle();

    final saved = (await repository.loadForDate(day)).single;
    expect(saved.hour, 19);
    expect(saved.foodName, 'Iced matcha · Almond Milk');
    expect(saved.servingLabel, '1 cup (est.)');
    expect(find.text('Meal log'), findsOneWidget);
    expect(find.text(saved.foodName).hitTestable(), findsOneWidget);
    expect(find.text('Add food').hitTestable(), findsWidgets);
    expect(find.text('Analyze photo'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'meal switch groups timed entries and saves new meals without an hour',
      (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await repository.add(entry('timed').copyWith(hour: 15));
    await show(tester, repository);
    final toggle = find.byKey(const ValueKey('meal-view-switch'));
    expect(tester.widget<Switch>(toggle).value, isFalse);
    await tap(tester, toggle);

    expect(find.byKey(const ValueKey('meal-timeline')), findsNothing);
    for (final name in ['Breakfast', 'Lunch', 'Snack', 'Dinner']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(tester.getTopLeft(find.text('Snack')).dy,
        lessThan(tester.getTopLeft(find.text('Dinner')).dy));
    expect(tester.getTopLeft(find.text('Oats')).dy,
        greaterThan(tester.getTopLeft(find.text('Breakfast')).dy));

    await tap(tester, find.byKey(const ValueKey('meal-add-snack')));
    await openManual(tester);
    await fill(tester);
    await tap(tester, find.text('Save meal'));
    final entries = await repository.loadForDate(day);
    final snack =
        entries.singleWhere((meal) => meal.category == MealCategory.snack);
    expect(snack.hour, isNull);
    expect(entries.singleWhere((meal) => meal.id == 'timed').hour, 15);

    await tester.pumpWidget(const SizedBox());
    await show(tester, repository);
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tap(tester, toggle);
    expect(find.byKey(const ValueKey('meal-timeline')), findsOneWidget);
  });

  testWidgets('saved Coach recipes open details and scale servings',
      (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    final plan = MealPlanPreview.fromJson({
      'schemaVersion': 1,
      'meals': [
        {
          'name': 'Air-fryer chicken bowl',
          'slot': 'breakfast',
          'date': '2026-10-11',
          'time': '07:00',
          'serving': '1 bowl',
          'ingredients': [
            {
              'name': 'Chicken, breast, cooked',
              'displayName': 'Chicken breast',
              'amount': 150,
              'unit': 'g'
            },
          ],
          'instructions': ['Prepare chicken | Pat it dry before seasoning.'],
          'nutrition': {'calories': 250, 'protein': 30, 'carbs': 20, 'fat': 5},
        },
      ],
    }, id: 'recipe');
    await CoachMealLog(open: () async => repository).saveReviewedPlan(plan);
    final saved = (await repository.loadForDate(day)).single;
    expect(saved.details?.ingredients.single.displayName, 'Chicken breast');

    await show(tester, repository);
    final card = find.text('Air-fryer chicken bowl');
    await scroll(tester, card, 120);
    await tap(tester, card);
    expect(find.text('Meal details'), findsOneWidget);
    final servings = find.widgetWithText(TextFormField, 'Servings');
    final save = find.widgetWithText(FilledButton, 'Save servings');
    final height =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final fieldRect = tester.getRect(servings);
    expect(fieldRect.left, lessThan(tester.getRect(save).left));
    expect(fieldRect.top, greaterThan(height * 0.75));
    expect(find.text('Each: 1 bowl'), findsOneWidget);

    await tester.enterText(servings, '2');
    const keyboardHeight = 180.0;
    tester.view.viewInsets =
        FakeViewPadding(bottom: keyboardHeight * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.getRect(save).bottom, lessThan(height - keyboardHeight));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    await scroll(tester, find.text('Chicken breast'), 150);
    expect(find.text('300 g'), findsOneWidget);
    await scroll(tester, find.text('Prepare chicken'), 150);
    expect(find.text('Pat it dry before seasoning.'), findsOneWidget);
    expect(tester.getRect(servings), fieldRect);
    await scroll(tester, find.text('Nutrition Facts'), 150);
    expect(find.text('Sodium —'), findsOneWidget);
    expect(find.textContaining('†'), findsNothing);
    await tap(tester, save);

    final updated = (await repository.loadForDate(day)).single;
    expect(updated.id, saved.id);
    expect(updated.servings, 2);
    expect(updated.details?.instructions, saved.details?.instructions);
    await CoachMealLog(open: () async => repository).saveReviewedPlan(plan);
    expect((await repository.loadForDate(day)).single.servings, 2);
  });

  testWidgets('zero servings prompts deletion confirmation', (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await repository.add(entry('zero-test'));

    await show(tester, repository);
    await foodAction(tester, 'Edit');

    await tester.enterText(
      find.byKey(const ValueKey('meal-field-2')),
      '0',
    );

    await scroll(tester, find.text('Save meal'), 200);
    await tap(tester, find.text('Save meal'));

    expect(find.text('Delete meal?'), findsOneWidget);

    await tap(tester, find.widgetWithText(TextButton, 'Cancel'));
    expect((await repository.loadForDate(day)).length, 1);

    await tap(tester, find.text('Save meal'));
    await tap(tester, find.widgetWithText(TextButton, 'Delete'));

    expect(await repository.loadForDate(day), isEmpty);
  });
  testWidgets('add scales totals edit keeps ID and confirmed delete removes it',
      (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await show(tester, repository);
    await tap(tester, addAt(7));
    await openManual(tester);
    await fill(tester);
    await tap(tester, find.text('Save meal'));
    final original = (await repository.loadForDate(day)).single;
    expect(original.hour, 7);
    expect(original.id, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(find.text('200/2200'), findsOneWidget);
    expect(find.text('10/150'), findsOneWidget);
    await foodAction(tester, 'Edit');
    await tap(tester, find.text('Meal details'));
    await tap(tester, find.text('Edit details'));
    await tester.enterText(
        find.byKey(const ValueKey('meal-field-0')), 'Edited rice');
    await scroll(tester, find.text('Save meal'), 200);
    await tap(tester, find.text('Save meal'));
    expect((await repository.loadForDate(day)).single.id, original.id);
    await foodAction(tester, 'Delete');
    await tap(tester, find.widgetWithText(TextButton, 'Delete').last);
    expect(await repository.loadForDate(day), isEmpty);
  });

  testWidgets('cancel deletion preserves identical meals and target ID',
      (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await repository.add(entry('a'));
    await repository.add(entry('b'));
    await show(tester, repository);
    await scroll(tester, find.byKey(const ValueKey('a')), 200);
    await foodAction(tester, 'Delete', entryId: 'a');
    await tap(tester, find.text('Cancel'));
    expect((await repository.loadForDate(day)).length, 2);
    await foodAction(tester, 'Delete', entryId: 'a');
    await tap(tester, find.widgetWithText(TextButton, 'Delete').last);
    expect((await repository.loadForDate(day)).single.id, 'b');
  });

  testWidgets('date navigation filters meals and opens date picker',
      (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await repository.add(entry('today'));
    await show(tester, repository);
    await tap(tester, find.byTooltip('Next day'));
    expect(find.text('0/2200'), findsOneWidget);
    await tap(tester, find.byTooltip('Previous day'));
    expect(find.text('100/2200'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('meal-date')));
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tap(tester, find.text('Cancel'));

    final localizations =
        MaterialLocalizations.of(tester.element(find.byType(MealLogScreen)));
    final saturday = DateTime(day.year, day.month, day.day - 1);
    await tester.tap(find.byKey(ValueKey(saturday)));
    await tester.pumpAndSettle();
    final dateButton = find.byKey(const ValueKey('meal-date'));
    final dateLabel = tester.widget<Text>(
        find.descendant(of: dateButton, matching: find.byType(Text)));
    expect(dateLabel.data, localizations.formatMediumDate(saturday));
    expect(find.text('0/2200'), findsOneWidget);
  });

  for (final firstBoundary in [true, false]) {
    testWidgets(
        '${firstBoundary ? "first" : "last"} date boundary keeps arrows and picker in range',
        (tester) async {
      final boundary = firstBoundary ? DateTime(1900) : DateTime(2100, 12, 31);
      final blockedTooltip = firstBoundary ? 'Previous day' : 'Next day';
      final inwardTooltip = firstBoundary ? 'Next day' : 'Previous day';
      final repository = MealLogRepository(MemoryMealLogStorage());
      await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
              body: MealLogScreen(
                  repository: repository, initialDate: boundary))));
      await tester.pumpAndSettle();
      final dateText = find.descendant(
          of: find.byKey(const ValueKey('meal-date')),
          matching: find.byType(Text));
      final originalLabel = tester.widget<Text>(dateText).data;
      expect(
          tester
              .widget<IconButton>(find.byWidgetPredicate((widget) =>
                  widget is IconButton && widget.tooltip == blockedTooltip))
              .onPressed,
          isNull);
      await tap(
          tester,
          find.byWidgetPredicate((widget) =>
              widget is IconButton && widget.tooltip == blockedTooltip));
      expect(tester.widget<Text>(dateText).data, originalLabel);
      await tap(tester, find.byKey(const ValueKey('meal-date')));
      final picker =
          tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
      expect(picker.initialDate, boundary);
      expect(picker.firstDate, DateTime(1900));
      expect(picker.lastDate, DateTime(2100, 12, 31));
      expect(tester.takeException(), isNull);
      await tap(tester, find.text('Cancel'));
      await tap(tester, find.byTooltip(inwardTooltip));
      expect(tester.widget<Text>(dateText).data, isNot(originalLabel));
      expect(
          tester
              .widget<IconButton>(find.byWidgetPredicate((widget) =>
                  widget is IconButton && widget.tooltip == blockedTooltip))
              .onPressed,
          isNotNull);
      await tap(
          tester,
          find.byWidgetPredicate((widget) =>
              widget is IconButton && widget.tooltip == blockedTooltip));
      expect(tester.widget<Text>(dateText).data, originalLabel);
      expect(
          tester
              .widget<IconButton>(find.byWidgetPredicate((widget) =>
                  widget is IconButton && widget.tooltip == blockedTooltip))
              .onPressed,
          isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'out-of-range initial date clamps to ${firstBoundary ? "first" : "last"} boundary',
        (tester) async {
      final boundary = firstBoundary ? DateTime(1900) : DateTime(2100, 12, 31);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: MealLogScreen(
                  repository: MealLogRepository(MemoryMealLogStorage()),
                  initialDate: firstBoundary
                      ? DateTime(1899, 12, 31)
                      : DateTime(2101)))));
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const ValueKey('meal-date')));
      expect(
          tester
              .widget<DatePickerDialog>(find.byType(DatePickerDialog))
              .initialDate,
          boundary);
      expect(tester.takeException(), isNull);
      await tap(tester, find.text('Cancel'));
    });
  }

  testWidgets('loading failure retry and save failure keep data visible',
      (tester) async {
    final storage = _ControlledStorage()..wait = Completer<void>();
    final repository = MealLogRepository(storage);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: MealLogScreen(repository: repository, initialDate: day))));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    storage.failRead = true;
    storage.wait!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Read failed. Please retry.'), findsOneWidget);
    storage.failRead = false;
    await tap(tester, find.text('Retry'));
    await tap(tester, addAt(7));
    await openManual(tester);
    await fill(tester);
    storage.failWrite = true;
    await tap(tester, find.text('Save meal'));
    expect(find.text('Could not save this meal. Check values and retry.'),
        findsOneWidget);
    expect(await repository.loadForDate(day), isEmpty);
    storage.failWrite = false;
    await tap(tester, find.text('Save meal'));
    expect((await repository.loadForDate(day)).length, 1);
  });

  testWidgets('invalid fields block saving', (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await show(tester, repository);
    await tap(tester, addAt(7));
    await openManual(tester);
    await scroll(tester, find.text('Save meal'), 200);
    await tap(tester, find.text('Save meal'));
    expect(await repository.loadForDate(day), isEmpty);
    expect(find.text('Enter zero or a positive number'), findsWidgets);
  });

  testWidgets(
      'native directory lookup failure shows retry without memory fallback',
      (tester) async {
    addTearDown((await tester.runAsync(useTestMealLogDirectory))!);
    final directory = PathProviderPlatform.instance as TestMealLogDirectory;
    directory.failLookup = true;
    await tester
        .pumpWidget(const MaterialApp(home: Scaffold(body: MealLogScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Could not locate saved meal storage. Please retry.'),
        findsOneWidget);
    expect(addAt(7), findsNothing);
    directory.failLookup = false;
    await tester.tap(find.text('Retry'));
    await settleNativeMeals(tester);
    expect(addAt(7), findsOneWidget);
  }, skip: kIsWeb);

  testWidgets('browser default uses labeled preview with a working form',
      (tester) async {
    await tester
        .pumpWidget(const MaterialApp(home: Scaffold(body: MealLogScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Browser preview \u2014 meals clear on refresh.'),
        findsOneWidget);
    await tap(tester, addAt(7));
    await openManual(tester);
    expect(find.text('Add meal'), findsOneWidget);
  }, skip: !kIsWeb);

  testWidgets('deleting a scrolled meal preserves the timeline position',
      (tester) async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    await repository.add(MealEntry(
      id: 'dinner',
      date: day,
      category: MealCategory.dinner,
      hour: 18,
      foodName: 'Dinner to delete',
      servingLabel: 'plate',
      servings: 1,
      nutritionPerServing:
          NutritionValues(calories: 350, protein: 25, carbs: 40, fat: 10),
    ));
    await show(tester, repository);
    await scroll(tester, find.text('Dinner to delete'), 200);
    await foodAction(tester, 'Delete', entryId: 'dinner');
    final position = tester.state<ScrollableState>(scrollable()).position;
    final before = position.pixels;
    expect(before, greaterThan(0));

    await tap(tester, find.widgetWithText(TextButton, 'Delete').last);

    expect(await repository.loadForDate(day), isEmpty);
    expect(position.pixels, closeTo(before, 1));
    expect(find.text('Dinner to delete'), findsNothing);
  });

  testWidgets('failed deletion preserves row and can be retried',
      (tester) async {
    final storage = _ControlledStorage();
    final repository = MealLogRepository(storage);
    await repository.add(entry('a'));
    await show(tester, repository);
    storage.failWrite = true;
    await foodAction(tester, 'Delete');
    await tap(tester, find.widgetWithText(TextButton, 'Delete').last);
    expect(
        find.text('Could not delete the meal. Please retry.'), findsOneWidget);
    expect((await repository.loadForDate(day)).single.id, 'a');
    storage.failWrite = false;
    await foodAction(tester, 'Delete');
    await tap(tester, find.widgetWithText(TextButton, 'Delete').last);
    expect(await repository.loadForDate(day), isEmpty);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('narrow phone at ${scale}x text scrolls without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await show(tester, MealLogRepository(MemoryMealLogStorage()));
      await scroll(tester, addAt(15), 200);
      expect(tester.takeException(), isNull);
      await tap(tester, addAt(15));
      await openManual(tester);
      await scroll(tester, find.text('Save meal'), 200);
      expect(tester.takeException(), isNull);
    });
  }
  test('secure meal IDs have 128-bit hexadecimal shape and are distinct', () {
    final ids = {for (var i = 0; i < 100; i++) createMealEntryId()};
    expect(ids.length, 100);
    expect(ids.every((id) => RegExp(r'^[0-9a-f]{32}$').hasMatch(id)), isTrue);
  });
}
