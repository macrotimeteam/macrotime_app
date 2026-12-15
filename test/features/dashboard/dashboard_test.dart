import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/dashboard/models/dashboard_summary.dart';
import 'package:macro_time/features/dashboard/presentation/dashboard_screen.dart';
import 'package:macro_time/features/dashboard/repositories/dashboard_repository.dart';
import 'package:macro_time/features/dashboard/repositories/live_dashboard_repository.dart';
import 'package:macro_time/features/dashboard/widgets/summary_card.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/memory_meal_log_storage.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../support/empty_preferences.dart';

Future<void> _pumpApp(
  WidgetTester tester, {
  VoidCallback? onOpenMealLog,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: DashboardScreen(
          // Explicit test data keeps widget tests independent of sign-in.
          repository: const SampleDashboardRepository(),
          initialDate: DateTime(2026, 3, 1),
          onOpenMealLog: onOpenMealLog,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(useEmptyPreferences);
  testWidgets('marks a planned meal as eaten without creating another entry',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final day = DateTime(2026, 3, 1);
    final meals = MealLogRepository(MemoryMealLogStorage());
    final repository = LiveDashboardRepository(
      openMeals: () => meals,
      profile: LocalProfileRepository(),
      userId: LocalProfileRepository.localUserId,
    );
    await meals.add(MealEntry(
      id: 'planned-rice-bowl',
      date: day,
      category: MealCategory.lunch,
      foodName: 'Rice bowl',
      servingLabel: '1 bowl',
      planned: true,
      servings: 2,
      nutritionPerServing:
          NutritionValues(calories: 200, protein: 10, carbs: 30, fat: 4),
    ));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
          body: DashboardScreen(
        repository: repository,
        initialDate: day,
        onMarkMealEaten: repository.markMealEaten,
      )),
    ));
    await tester.pumpAndSettle();

    NutrientSummary energy() =>
        tester.widget<EnergyCard>(find.byType(EnergyCard)).energy;
    expect(energy().amount, 0);
    expect(energy().planned, 400);
    final mark = find.text('Mark as eaten');
    await tester.ensureVisible(mark);
    await tester.tap(mark);
    await tester.pumpAndSettle();
    expect(mark, findsNothing);
    expect(energy().amount, 400);
    expect(energy().planned, isNull);
    final meal = (await meals.loadForDate(day)).single;
    expect(meal.id, 'planned-rice-bowl');
    expect(meal.servings, 2);
    expect(meal.planned, isFalse);
    final revision = meals.revision;
    await meals.markEaten(meal.id);
    expect(meals.revision, revision);
  });

  test('unknown nutrition stays unknown and over-goal progress is bounded', () {
    const unknown = NutrientSummary('Calories', null, 2200, 'kcal');
    expect(unknown.progress, isNull);
    expect(unknown.remaining, isNull);
    const over = NutrientSummary('Calories', 2400, 2200, 'kcal');
    expect(over.progress, 1);
    expect(over.remaining, -200);
    expect(const NutrientSummary('Calories', 0, 0, 'kcal').progress, isNull);
  });

  test('sample days preserve calendar dates across month boundaries', () async {
    final data = await const SampleDashboardRepository().load(
      DateTime(2026, 3, 1),
    );
    expect(data.date, DateTime(2026, 3, 1));
    expect(data.week.first.date, DateTime(2026, 2, 23));
    expect(data.week.last.date, data.date);
    expect(
      data.meals.fold<int>(0, (sum, meal) => sum + meal.calories!),
      data.energy.amount,
    );
  });

  testWidgets(
      'preview controls are removed and meal shortcut calls its callback',
      (tester) async {
    var mealLogRequested = false;

    await _pumpApp(
      tester,
      onOpenMealLog: () {
        mealLogRequested = true;
      },
    );

    expect(find.text('ON-DEVICE PREVIEW · SAMPLE DATA'), findsNothing);
    expect(find.byTooltip('Preview states'), findsNothing);
    expect(find.text('DAILY ENERGY'), findsOneWidget);

    final shortcut = find.widgetWithText(ListTile, 'Meal Log');

    await tester.ensureVisible(shortcut);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();

    expect(mealLogRequested, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a stale response cannot overwrite the selected date', (
    tester,
  ) async {
    final repository = _DelayedRepository();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DashboardScreen(
            repository: repository,
            initialDate: DateTime(2026, 3, 1),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Next day'));
    await tester.pump();
    repository.requests[1].complete(
      await const SampleDashboardRepository().load(DateTime(2026, 3, 2)),
    );
    await tester.pump();
    repository.requests[0].complete(
      await const SampleDashboardRepository().load(DateTime(2026, 3, 1)),
    );
    await tester.pumpAndSettle();
    expect(find.text('1280'), findsOneWidget);
    expect(find.text('1720'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('repository failure shows retry and retry recovers', (
    tester,
  ) async {
    final repository = _DelayedRepository();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: DashboardScreen(repository: repository)),
      ),
    );
    repository.requests[0].completeError(StateError('offline'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    repository.requests[1].complete(
      await const SampleDashboardRepository().load(DateTime(2026, 3, 1)),
    );
    await tester.pumpAndSettle();
    expect(find.text('DAILY ENERGY'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('all dashboard sections fit at 320px and ${scale}x text', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpApp(tester);
      await tester.pumpAndSettle();
      for (final label in [
        'Your macros',
        'On your plate',
        'The bigger picture',
        'Keep your day moving',
      ]) {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.getRect(find.text(label)).right, lessThanOrEqualTo(320));
      }
      await tester.ensureVisible(find.text('Greek yogurt & berries'));
      await tester.tap(find.text('Greek yogurt & berries'));
      await tester.pumpAndSettle();
      expect(find.text('1 bowl').first, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

class _DelayedRepository implements DashboardRepository {
  final requests = <Completer<DashboardSummary>>[];
  @override
  Future<DashboardSummary> load(DateTime date) {
    final request = Completer<DashboardSummary>();
    requests.add(request);
    return request.future;
  }
}
