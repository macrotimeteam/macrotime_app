import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/ai_coach/services/coach_meal_log.dart';
import 'package:macro_time/features/meal_log/presentation/meal_log_screen.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/memory_meal_log_storage.dart';
import 'package:macro_time/features/profile/data/daily_tracking_repository.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';
import 'package:macro_time/features/profile/models/daily_tracking.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';
import 'package:macro_time/features/profile/presentation/profile_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/load_app_fonts.dart';

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> enter(WidgetTester tester, String label, String value) async {
  await tester.enterText(find.widgetWithText(TextField, label), value);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  setUpAll(() async {
    await FoodDataCentral.load();
    await FoodDataCentral.loadSearchFoods();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: const Scaffold(body: ProfileScreen()),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Profile opens on starter targets with editing on separate pages',
      (tester) async {
    await LocalProfileRepository().saveNutritionGoals(
      LocalProfileRepository.localUserId,
      NutritionGoals(calories: 1900, protein: 130, carbs: 170, fat: 60),
    );
    await open(tester);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Daily nutrition goals'), findsOneWidget);
    expect(find.text('2,200'), findsOneWidget);
    expect(
        find.text('Temporary targets until you set your own.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Food Preferences'), findsOneWidget);
    final log = MealLogRepository(MemoryMealLogStorage());
    final context = await CoachMealLog(open: () async => log).readContext({
      'currentDate': '2026-11-30',
      'message': 'Plan my meals for today',
    });
    expect(context.context['fallbackGoals'], NutritionGoals.starter.toMap());
    expect(context.context['localGoals'], isNull);
  });

  testWidgets('guided setup reviews, saves, and reloads shared nutrition goals',
      (tester) async {
    await open(tester);
    final next = find.text('Continue');
    await tap(tester, find.text('Change goals'));
    await tap(tester, next);
    expect(find.text('Enter an age from 19 to 120.'), findsOneWidget);
    await enter(tester, 'Age in years', '35');
    await tap(tester, next);
    await tap(tester, find.text('Female equation'));
    await tap(tester, next);
    await tap(tester, find.text('Metric'));
    await enter(tester, 'Height in cm', '170');
    await tap(tester, next);
    await enter(tester, 'Weight in kg', '75');
    await tap(tester, next);
    await tap(tester, find.text('Maintain weight'));
    await tap(tester, next);
    await tap(tester, find.text('3'));
    await tap(tester, next);
    await tap(tester, find.text('Lightly active'));
    await tap(tester, next);

    expect(find.text('Your answers'), findsOneWidget);
    expect(find.text('2,360'), findsOneWidget);
    final repository = LocalProfileRepository();
    const user = LocalProfileRepository.localUserId;
    expect(await repository.getNutritionGoals(user), isNull);
    await tap(tester, find.text('Save goals'));
    expect(find.text('2,360'), findsOneWidget);
    final answers = await repository.getGoalAssessment(user);
    expect(answers?.weightKg, 75);
    expect(answers?.workoutsPerWeek, 3);
    final goals = (await repository.getNutritionGoals(user))!;
    expect(goals.calories, 2360);
    expect(goals.protein, 148);

    final log = MealLogRepository(MemoryMealLogStorage());
    final coach = CoachMealLog(open: () async => log);
    final snapshot = await coach.readContext({
      'currentDate': '2026-11-30',
      'message': 'Plan my meals today',
    });
    expect(snapshot.context['localGoals'], goals.toMap());

    await tap(tester, find.text('Change goals'));
    expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Age in years'))
            .controller
            ?.text,
        '35');

    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      theme: AppTheme.light,
      home: MealLogScreen(
        repository: log,
        initialDate: DateTime(2026, 11, 30),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('0/2360'), findsOneWidget);
  });

  testWidgets('food preferences can add and remove searchable chips',
      (tester) async {
    await open(tester);
    await tap(tester, find.text('Food Preferences'));
    await tap(tester, find.text('Allergies'));
    await enter(tester, 'Search or enter a name', 'Peanuts');
    await tap(tester, find.widgetWithText(ListTile, 'Peanuts'));
    expect(find.widgetWithText(InputChip, 'Peanuts'), findsOneWidget);
    await tap(tester, find.byTooltip('Remove Peanuts'));
    expect(find.widgetWithText(InputChip, 'Peanuts'), findsNothing);
    await enter(tester, 'Search or enter a name', 'Sesame');
    await tap(tester, find.widgetWithText(ListTile, 'Sesame'));
    await tap(tester, find.text('Done'));
    await tap(tester, find.text('Save preferences'));
    final saved = await LocalProfileRepository()
        .getFoodProfile(LocalProfileRepository.localUserId);
    expect(saved?.allergies, ['Sesame']);
    expect(saved?.allergiesEstablished, true);
  });

  testWidgets('daily weight reopens and can be updated without changing goals',
      (tester) async {
    await open(tester);
    await tap(tester, find.text('Weight Log'));
    await enter(tester, 'Weight', '180');
    await tap(tester, find.text('Save weight'));
    expect(find.text('180 lb'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Weight Log'));
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '180');
    await tap(tester, find.text('kg'));
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '81.65');
    await enter(tester, 'Weight', '81');
    await tap(tester, find.text('Save weight'));
    final entries = await DailyTrackingRepository.instance.loadWeights();
    expect(entries.values, [81]);
    expect(
        await LocalProfileRepository()
            .getConfirmedNutritionGoals(LocalProfileRepository.localUserId),
        isNull);
  });

  testWidgets('a shift asks whether the user can eat and reaches Coach',
      (tester) async {
    await open(tester);
    await tap(tester, find.text('Work Schedule'));
    await tap(tester, find.text('Add shift'));
    await tap(tester, find.text('Start time'));
    await tap(tester, find.text('OK'));
    await tap(tester, find.text('End time'));
    await tap(tester, find.text('OK'));
    await tap(tester, find.text('Continue'));
    expect(find.text('Can you eat during this shift?'), findsOneWidget);
    await tap(tester, find.text('No'));
    await tap(tester, find.text('Save shift'));
    expect(find.textContaining('Meals before or after work'), findsOneWidget);
    final now = DateTime.now();
    final repo = DailyTrackingRepository.instance;
    final previousDay = DateTime(now.year, now.month, now.day - 8);
    final overnight = WorkShift(
        date: previousDay,
        start: 1320,
        end: 360,
        mealAccess: WorkMealAccess.breakOnly,
        breakStart: 60,
        breakEnd: 90);
    await repo.saveShift(overnight);
    final log = MealLogRepository(MemoryMealLogStorage());
    final context = await CoachMealLog(open: () async => log).readContext({
      'currentDate': now.toIso8601String().substring(0, 10),
      'message': 'Plan my meals for today',
    });
    final shifts = context.context['workShifts'] as List;
    expect(shifts.first, overnight.toCoachJson());
    expect(shifts.last, containsPair('mealAccess', 'none'));
    expect(context.context.containsKey('weight'), isFalse);
  });

  testWidgets('food likes show matching USDA names while typing',
      (tester) async {
    await open(tester);
    await tap(tester, find.text('Food Preferences'));
    await tap(tester, find.text('Foods I like'));
    await tester.enterText(
        find.widgetWithText(TextField, 'Search or enter a name'), 'chicken br');
    await tester.pump();
    expect(find.text('Chicken Breast'), findsOneWidget);
  });

  testWidgets('Profile cooking tools persist and become a Coach constraint',
      (tester) async {
    await open(tester);
    expect(find.text('Search Food Database'), findsNothing);
    await tap(tester, find.text('Cooking tools'));
    await tap(tester, find.text('Air fryer'));
    await tap(tester, find.text('Rice cooker'));
    await tap(tester, find.text('Use only my cooking tools'));
    await tap(tester, find.text('Save cooking tools'));
    final log = MealLogRepository(MemoryMealLogStorage());
    final coach = CoachMealLog(open: () async => log);
    final snapshot = await coach.readContext({
      'currentDate': '2026-11-30',
      'message': 'Plan my meals today',
    });
    expect(snapshot.context['localKitchenEquipment'], {
      'tools': ['Air fryer', 'Rice cooker'],
      'onlyAvailable': true,
    });
    await tap(tester, find.text('Cooking tools'));
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue);
    expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Oven'))
            .selected,
        isFalse);
  });

  testWidgets('profile and question page fit a narrow phone at 2x text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester);
    expect(find.text('Profile'), findsOneWidget);
    await tap(tester, find.text('Change goals'));
    expect(find.text('Set nutrition goals'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
