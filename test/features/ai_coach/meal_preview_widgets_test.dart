import 'package:macro_time/features/ai_coach/data/coach_chat_repository.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/services/coach_meal_log.dart';
import 'package:macro_time/features/ai_coach/services/coach_turn_service.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/memory_meal_log_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/presentation/meal_details_screen.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_preview_card.dart';
import 'package:macro_time/core/widgets/nutrition_facts_panel.dart';
import 'package:macro_time/core/widgets/food_icon.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show FakeClient;
import 'meal_plan_controller_test.dart' show FakeMealPlans;
import 'meal_preview_test.dart' show planFixture, previewFixture;

Widget host(Widget child) =>
    MaterialApp(theme: AppTheme.light, home: Scaffold(body: child));

class RestaurantTurn implements CoachTurnService {
  @override
  Future<CoachTurnResult> run(
      Map<String, Object?> request, MealPlanPreview? current) async {
    final row = {
      'id': 'recorded-lunch',
      'name': 'In-N-Out Burger Double-Double',
      'slot': 'lunch',
      'date': request['currentDate'],
      'time': '12:30',
      'serving': '1 burger (287 g)',
      'nutrition': {'calories': 610, 'protein': 34, 'carbs': 42, 'fat': 34},
    };
    return CoachTurnResult.parse({
      'schemaVersion': 1,
      'requestId': request['requestId'],
      'baseVersion': null,
      'message': 'Logged your lunch.',
      'kind': 'complete',
      'planChanged': false,
      'plan': null,
      'goals': request['fallbackGoals'],
      'temporaryGoals': true,
      'focusMealIds': [],
      'receipts': [
        {'id': 'log', 'tool': 'log_restaurant_food', 'changedPlan': false}
      ],
      'localChanges': {
        'upserts': [
          {...row, 'planned': false, 'servings': 1}
        ],
        'deletes': []
      },
      'loggedMeals': [
        {
          ...row,
          'loggedEntryId': row['id'],
          'ingredients': [],
          'instructions': [],
          'source': {
            'name': 'In-N-Out Burger',
            'brand': 'In-N-Out Burger',
            'url': 'https://www.in-n-out.com/menu/nutrition-info'
          },
        }
      ],
    }, request, current);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  testWidgets('Coach records a restaurant meal and opens its read-only label',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = MealLogRepository(MemoryMealLogStorage());
    final mealLog = CoachMealLog(open: () async => repository);
    final controller = CoachController(FakeClient(),
        turnService: RestaurantTurn(), mealLog: mealLog);
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: controller)));
    controller.send('I ate an In-N-Out Double-Double for lunch');
    await tester.pumpAndSettle();
    expect(controller.error, isNull);
    final entry = (await repository.loadForDate(DateTime.now())).single;
    expect(entry.nutritionPerServing.calories, 610);
    expect(entry.hour, 12);
    expect(entry.minute, 30);
    final context = await mealLog.readContext({
      'currentDate': entry.date.toIso8601String().split('T').first,
      'message': 'Adjust the plan around lunch',
    });
    final logged = (context.context['localMeals'] as List).single as Map;
    expect(logged['savedSource'], {
      'name': 'In-N-Out Burger',
      'brand': 'In-N-Out Burger',
      'url': 'https://www.in-n-out.com/menu/nutrition-info',
    });
    expect(find.byType(MealPreviewCard), findsOneWidget);
    expect(tester.widget<FoodIcon>(find.byType(FoodIcon)).kind,
        FoodIconKind.burger);
    final brandLabel = tester.widget<Text>(find.text('In-N-Out Burger'));
    final itemLabel = tester.widget<Text>(find.text('Double-Double'));
    expect(brandLabel.style!.color, itemLabel.style!.color);
    expect(brandLabel.style!.fontSize, lessThan(itemLabel.style!.fontSize!));
    await tester.tap(find.byType(MealPreviewCard));
    await tester.pumpAndSettle();
    expect(find.text('Nutrition Facts'), findsOneWidget);
    expect(find.text('Nutrition source: In-N-Out Burger'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Instructions'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'a saved build 63 chat shows both dinner cards above Save Meal Plan',
      (tester) async {
    Map<String, Object?> restaurantItem(String id, String name, int calories) =>
        {
          'id': id,
          'loggedEntryId': 'logged-$id',
          'name': name,
          'slot': 'dinner',
          'date': '2026-11-30',
          'time': '18:30',
          'serving': '1 serving',
          'nutrition': {
            'calories': calories,
            'protein': 15,
            'carbs': 40,
            'fat': 34
          },
          'ingredients': [],
          'instructions': [],
          'source': {
            'name': 'In-N-Out',
            'url': 'https://www.in-n-out.com/menu'
          },
        };
    final plan = MealPlanPreview.fromToolResult({
      'schemaVersion': 1,
      'meals': [
        restaurantItem('burger', 'Double-Double', 610),
        {
          ...previewFixture().meals.first.toJson(),
          'id': 'snack',
          'name': 'Greek Yogurt Bowl',
          'slot': 'snack',
          'date': '2026-11-30',
          'time': '21:00',
        },
      ],
    },
        id: 'old-plan',
        goals: MealPlanningGoals.temporaryDefaults,
        temporaryGoals: true);
    final fries = MealPreview.fromJson(
        restaurantItem('fries', 'Animal Style Fries', 750),
        id: 'fries');
    final storage = MemoryMealLogStorage();
    final chats = CoachChatRepository(open: () async => storage);
    await chats.save((
      activeId: 'old-chat',
      handledJobId: null,
      chats: [
        CoachChat(id: 'old-chat', updatedAt: DateTime.now(), messages: [
          const CoachMessage(
              id: 1, role: CoachRole.user, text: 'I had a burger and fries'),
          CoachMessage(
              id: 2,
              role: CoachRole.assistant,
              text: 'Logged your dinner.',
              plan: plan,
              loggedMeals: [fries]),
        ]),
      ]
    ));
    final controller = CoachController(FakeClient(), chatRepository: chats);
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: controller)));
    await tester.pumpAndSettle();

    final review = find.byType(MealPlanReview);
    final cards = tester.widgetList<MealPreviewCard>(
        find.descendant(of: review, matching: find.byType(MealPreviewCard)));
    expect(cards.map((card) => card.meal.name),
        ['Double-Double', 'Animal Style Fries', 'Greek Yogurt Bowl']);
    final friesCard =
        find.widgetWithText(MealPreviewCard, 'Animal Style Fries');
    expect(
        tester
            .widget<FoodIcon>(
                find.descendant(of: friesCard, matching: find.byType(FoodIcon)))
            .kind,
        FoodIconKind.fries);
    expect(cards.take(2).map((card) => card.meal.nutrition['calories']),
        [610, 750]);
    expect(find.text('Animal Style Fries'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Animal Style Fries')).dy,
        lessThan(tester.getTopLeft(find.text('Save Meal Plan')).dy));
  });

  test('saving a reviewed plan is idempotent and keeps actual meals', () async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    final mealLog = CoachMealLog(open: () async => repository);
    final plan = previewFixture();
    final first = plan.meals.first;
    await mealLog.apply({
      'upserts': [
        {
          'id': 'actual',
          'date': '2026-11-10',
          'slot': first.slot,
          'name': 'Already logged',
          'serving': '1 bowl',
          'servings': 1,
          'time': '07:00',
          'planned': false,
          'nutrition': first.nutrition.values,
        }
      ],
      'deletes': [],
    }, {});
    await mealLog.saveReviewedPlan(plan);
    await mealLog.saveReviewedPlan(plan);
    final entries = await repository.loadForDate(first.date!);
    expect(entries.where((e) => e.id == 'actual').single.planned, isFalse);
    expect(
        entries.where((e) => e.planned).single.foodName, plan.meals.last.name);
  });

  test('resaving a plan adjusts its existing entry and preserves eaten meals',
      () async {
    final repository = MealLogRepository(MemoryMealLogStorage());
    final mealLog = CoachMealLog(open: () async => repository);
    final plan = previewFixture();
    final first = plan.meals.first;
    final second = plan.meals.last;
    await mealLog.saveReviewedPlan(plan);
    final entries = await repository.loadForDate(first.date!);
    final eaten = entries.singleWhere((entry) => entry.id == 'plan-${first.id}');
    await mealLog.apply({
      'upserts': [
        {
          'id': eaten.id,
          'date': first.date!.toIso8601String().substring(0, 10),
          'slot': first.slot,
          'name': eaten.foodName,
          'serving': eaten.servingLabel,
          'servings': eaten.servings,
          'time': first.time,
          'planned': false,
          'nutrition': first.nutrition.values,
        },
      ],
      'deletes': [],
    }, {eaten.id: eaten});
    final revised = MealPlanPreview.fromToolResult({
      'schemaVersion': 1,
      'meals': [
        {...first.toJson(), 'id': first.id, 'time': '10:30'},
        {...second.toJson(), 'id': second.id, 'time': '19:45'},
      ]
    }, id: 'revision', goals: plan.goals, temporaryGoals: plan.temporaryGoals);
    await mealLog.saveReviewedPlan(revised);

    final updated = await repository.loadForDate(first.date!);
    expect(updated, hasLength(2));
    final actual = updated.singleWhere((entry) => entry.id == eaten.id);
    expect(actual.planned, isFalse);
    expect(actual.hour, eaten.hour);
    final planned = updated.singleWhere((entry) => entry.planned);
    expect(planned.id, 'plan-${second.id}');
    expect((planned.hour, planned.minute), (19, 45));
  });

  testWidgets(
      'compact card shows meal, slot, local time and macro summary as a button',
      (tester) async {
    final meal = previewFixture().meals.first;
    var tapped = false;
    await tester.pumpWidget(
        host(MealPreviewCard(meal: meal, onTap: () => tapped = true)));
    expect(find.text('Greek Yogurt Protein Bowl'), findsOneWidget);
    expect(find.text('BREAKFAST'), findsOneWidget);
    expect(find.text('8:00 AM'), findsOneWidget);
    expect(find.text('430 cal · 35P · 46C · 12F'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    expect(
        find.bySemanticsLabel(
            RegExp('Review breakfast, Greek Yogurt Protein Bowl')),
        findsOneWidget);
    await tester.tap(find.byType(MealPreviewCard));
    expect(tapped, isTrue);
    semantics.dispose();
  });
  testWidgets(
      'plan groups dates in calendar order and preserves meal order within each date',
      (tester) async {
    final root = planFixture();
    root['meals'][0]['date'] = '2026-11-11';
    final plan = MealPlanPreview.fromJson(root, id: 'grouped');
    await tester.pumpWidget(
        host(SingleChildScrollView(child: MealPlanReview(plan: plan))));
    expect(find.byType(MealPreviewCard), findsNWidgets(2));
    final localizations =
        MaterialLocalizations.of(tester.element(find.byType(MealPlanReview)));
    expect(
        tester
            .getTopLeft(
                find.text(localizations.formatFullDate(DateTime(2026, 11, 10))))
            .dy,
        lessThan(tester
            .getTopLeft(
                find.text(localizations.formatFullDate(DateTime(2026, 11, 11))))
            .dy));
    expect(tester.getTopLeft(find.text('Grilled Chicken Quinoa Bowl')).dy,
        lessThan(tester.getTopLeft(find.text('Greek Yogurt Protein Bowl')).dy));
    expect(find.text('Estimated nutrition · Review only, nothing saved'),
        findsOneWidget);
  });
  testWidgets(
      'undated ideas and missing times remain reviewable without invented metadata',
      (tester) async {
    final root = planFixture();
    for (final meal in root['meals']) {
      meal.remove('date');
      meal.remove('time');
    }
    await tester.pumpWidget(host(SingleChildScrollView(
        child: MealPlanReview(
            plan: MealPlanPreview.fromJson(root, id: 'ideas')))));
    expect(find.text('Meal ideas'), findsOneWidget);
    expect(find.text('8:00 AM'), findsNothing);
    expect(find.byType(MealPreviewCard), findsNWidgets(2));
  });
  testWidgets('nutrition panel shows known zero, unknown rows and no sugar DV',
      (tester) async {
    final n = MealNutrition.fromJson({
      'calories': 430,
      'protein': 35,
      'carbs': 46,
      'fat': 12,
      'sodium': 0,
      'fiber': 7,
      'totalSugars': 5
    });
    await tester.pumpWidget(host(SingleChildScrollView(
        child: NutritionFactsPanel(nutrition: n.values, serving: '1 bowl'))));
    expect(find.text('Nutrition Facts'), findsOneWidget);
    expect(find.text('Serving size 1 bowl'), findsOneWidget);
    expect(find.text('Calories'), findsOneWidget);
    expect(find.text('430'), findsOneWidget);
    expect(find.text('Sodium 0 mg'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('Dietary Fiber 7 g'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('Saturated Fat —'), findsOneWidget);
    expect(find.text('Vitamin D —'), findsOneWidget);
    expect(find.text('Includes Added Sugars —'), findsOneWidget);
    expect(find.text('A dash indicates unavailable nutrient data.'),
        findsOneWidget);
    expect(find.textContaining('†'), findsNothing);
    final sugarRow = find
        .ancestor(of: find.text('Total Sugars 5 g'), matching: find.byType(Row))
        .first;
    expect(find.descendant(of: sugarRow, matching: find.textContaining('%')),
        findsNothing);
  });
  testWidgets(
      'all known nutrients have their correct units and reference percentages',
      (tester) async {
    final n = MealNutrition.fromJson({
      'calories': 100,
      'protein': 50,
      'carbs': 275,
      'fat': 78,
      'saturatedFat': 20,
      'transFat': 0,
      'cholesterol': 300,
      'sodium': 2300,
      'fiber': 28,
      'totalSugars': 20,
      'addedSugars': 50,
      'vitaminD': 20,
      'calcium': 1300,
      'iron': 18,
      'potassium': 4700
    });
    await tester.pumpWidget(host(SingleChildScrollView(
        child:
            NutritionFactsPanel(nutrition: n.values, serving: '1 serving'))));
    expect(find.text('Vitamin D 20 mcg'), findsOneWidget);
    expect(find.text('Calcium 1300 mg'), findsOneWidget);
    expect(find.text('Iron 18 mg'), findsOneWidget);
    expect(find.text('Potassium 4700 mg'), findsOneWidget);
    expect(find.text('Trans Fat 0 g'), findsOneWidget);
    expect(find.text('Includes Added Sugars 50 g'), findsOneWidget);
    final addedRow = find
        .ancestor(
            of: find.text('Includes Added Sugars 50 g'),
            matching: find.byType(Padding))
        .first;
    expect(tester.widget<Padding>(addedRow).padding,
        const EdgeInsets.fromLTRB(22, 2, 0, 3));
    for (final label in [
      'Total Fat 78 g',
      'Saturated Fat 20 g',
      'Cholesterol 300 mg',
      'Sodium 2300 mg',
      'Total Carbohydrate 275 g',
      'Dietary Fiber 28 g',
      'Total Sugars 20 g',
      'Protein 50 g'
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('100%'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('card and full details work at 320px and ${scale}x text',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(host(SingleChildScrollView(
          child: MealPlanReview(plan: previewFixture()))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Greek Yogurt Protein Bowl'));
      await tester.tap(find.text('Greek Yogurt Protein Bowl'));
      await tester.pumpAndSettle();
      expect(find.byType(MealDetailsScreen), findsOneWidget);
      expect(find.text('BREAKFAST · 8:00 AM'), findsOneWidget);
      expect(find.text('Serving: 1 bowl'), findsOneWidget);
      for (final content in [
        find.textContaining('Nothing has been saved.'),
        find.text('Nutrition summary'),
        find.text('Ingredients'),
        find.textContaining('Greek yogurt, plain'),
        find.text('200 g'),
        find.text('Instructions'),
        find.text('Spoon the yogurt into a bowl.'),
        find.text('Top with blueberries and serve.'),
      ]) {
        await tester.scrollUntilVisible(content, 120);
        await tester.pumpAndSettle();
        expect(content.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.scrollUntilVisible(find.text('Nutrition Facts'), 180);
      await tester.pumpAndSettle();
      expect(find.text('Nutrition Facts').hitTestable(), findsOneWidget);
      expect(find.text('1.', skipOffstage: false), findsOneWidget);
      expect(find.text('2.', skipOffstage: false), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(MealPlanReview), findsOneWidget);
      expect(find.byType(MealPreviewCard), findsNWidgets(2));
    });
  }

  testWidgets(
      'injected meal service renders cards in chat, opens details and preserves conversation on return',
      (tester) async {
    final client = FakeClient();
    final plans = FakeMealPlans();
    final controller = CoachController(client, mealPlanService: plans);
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: controller)));
    await tester.enterText(
        find.byType(TextField), 'make me a meal plan for tomorrow');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    expect(find.text('Planning your meals…'), findsOneWidget);
    plans.complete(0);
    await tester.pumpAndSettle();
    expect(client.prompts, isEmpty);
    expect(find.byType(MealPlanReview), findsOneWidget);
    expect(find.byType(MealPreviewCard), findsNWidgets(2));
    expect(find.widgetWithText(SelectableText, controller.messages.last.text),
        findsNothing);
    await tester.ensureVisible(find.text('Grilled Chicken Quinoa Bowl'));
    await tester.tap(find.text('Grilled Chicken Quinoa Bowl'));
    await tester.pumpAndSettle();
    expect(find.byType(MealDetailsScreen), findsOneWidget);
    expect(find.textContaining('Chicken breast'), findsOneWidget);
    expect(find.text('150 g'), findsNWidgets(2));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(controller.messages.length, 2);
    expect(find.byType(MealPlanReview), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('leaving Coach cancels a plan and suppresses late cards',
      (tester) async {
    final plans = FakeMealPlans();
    final controller = CoachController(FakeClient(), mealPlanService: plans);
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: controller)));
    controller.send('plan my meals today');
    await tester.pump();
    await tester
        .pumpWidget(host(AiCoachScreen(controller: controller, active: false)));
    plans.complete(0);
    await tester.pumpAndSettle();
    expect(controller.busy, isFalse);
    expect(controller.messages.last.plan, isNull);
    expect(find.byType(MealPlanReview), findsNothing);
    expect(find.text('Response incomplete'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
