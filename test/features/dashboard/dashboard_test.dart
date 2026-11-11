import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/app/macro_time_app.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/dashboard/models/dashboard_summary.dart';
import 'package:macro_time/features/dashboard/presentation/dashboard_screen.dart';
import 'package:macro_time/features/dashboard/repositories/dashboard_repository.dart';
import 'package:macro_time/features/meal_log/presentation/meal_log_screen.dart';
import '../../support/empty_preferences.dart';
import '../../support/meal_log_directory.dart';

Future<void> _pumpApp(WidgetTester tester) async {
  final cleanup = (await tester.runAsync(useTestMealLogDirectory))!;
  addTearDown(cleanup);
  await tester.pumpWidget(const MacroTimeApp());
  await settleNativeMeals(tester,
      within: find.byType(MealLogScreen, skipOffstage: false));
}

void main() {
  setUp(useEmptyPreferences);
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

  testWidgets('sample states recover and shortcuts navigate', (tester) async {
    await _pumpApp(tester);
    await tester.pumpAndSettle();
    expect(find.text('ON-DEVICE PREVIEW · SAMPLE DATA'), findsOneWidget);
    await tester.tap(find.byTooltip('Preview states'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unavailable data'));
    await tester.pumpAndSettle();
    expect(find.text('Your day is unavailable'), findsOneWidget);
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('DAILY ENERGY'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Preview states'));
    await tester.tap(find.byTooltip('Preview states'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Empty day'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Explore Meal Log'));
    await tester.tap(find.text('Explore Meal Log'));
    await tester.pumpAndSettle();
    expect(find.text('No meals logged for this date.'), findsOneWidget);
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
