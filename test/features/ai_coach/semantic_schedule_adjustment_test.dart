import 'dart:convert';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_target_selection.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_meal_plan_adjustment_service.dart';
import 'package:macro_time/features/ai_coach/services/meal_adjustment_intent.dart';
import 'package:macro_time/features/ai_coach/services/meal_schedule_intent.dart';
import 'package:macro_time/features/ai_coach/widgets/animated_coach_status.dart';
import 'package:macro_time/features/ai_coach/widgets/coach_response_text.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import 'package:macro_time/features/ai_coach/widgets/planning_status.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show tick;
import 'meal_plan_adjustment_test.dart'
    show AdjustmentHarness, adjustmentFixture, replacementsFor;
import 'meal_planning_presentation_test.dart' show host;
import 'meal_schedule_test.dart' show timePatch;

Map<String, dynamic> fishPlan(String species) {
  final raw = adjustmentFixture();
  raw['meals'][3]['name'] = 'Baked $species with Quinoa and Asparagus';
  raw['meals'][3]['ingredients'][0]['name'] = species;
  return raw;
}

Map<String, Object?> semanticReplacement(MealPlanPreview plan) => {
      ...replacementsFor(plan),
      'targetMealIds': [plan.meals.last.id],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  for (final species in ['cod', 'salmon', 'tuna']) {
    test(
        'fish category replaces only $species without local taxonomy or clarification',
        () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed(fixture: fishPlan(species));
      await tick();
      final old = h.coach.currentPlan!;
      expect(mealAdjustmentTargets("I don't like fish", old), isEmpty);
      h.coach.send("I don't like fish");
      await tick();
      expect(h.coach.adjusting, isTrue);
      expect(h.coach.pendingAdjustment, isNull);
      expect(h.client.prompts, isEmpty);
      expect(h.payloads.single['message'], "I don't like fish");
      h.pending.single.complete(semanticReplacement(old));
      await tick();
      final updated = h.coach.currentPlan!;
      for (var i = 0; i < 3; i++) {
        expect(updated.meals[i], same(old.meals[i]));
      }
      expect(updated.meals.last.name, 'Roasted chicken with quinoa');
      expect(jsonEncode(updated.meals.last.toJson()), isNot(contains(species)));
      expect(h.coach.messages.where((m) => m.plan != null).single.plan,
          same(updated));
      expect(
          h.coach.messages
              .any((m) => m.text == 'Which meal would you like me to adjust?'),
          isFalse);
      expect(
          h.coach.messages.any((m) => m.text == "I don't like fish"), isTrue);
    });
  }
  test(
      'no confident semantic match resumes clarification with original exclusion intact',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: fishPlan('cod'));
    await tick();
    final old = h.coach.currentPlan!;
    h.coach.send("I don't like fish");
    await tick();
    h.pending.single.complete({'schemaVersion': 1, 'needsClarification': true});
    await tick();
    expect(h.coach.error, isNull);
    expect(h.coach.busy, isFalse);
    expect(h.coach.pendingAdjustment!.originalRequest, "I don't like fish");
    expect(h.coach.currentPlan, same(old));
    expect(
        h.coach.messages.last.text, 'Which meal would you like me to adjust?');
    h.coach.send('cod');
    await tick();
    expect(h.payloads.last['message'], "I don't like fish");
    expect(h.payloads.last['clarification'], 'cod');
    h.pending.last.complete(replacementsFor(old));
    await tick();
    expect(h.coach.currentPlan!.meals.last.name, 'Roasted chicken with quinoa');
  });
  test('vague references stay local instead of guessing targets', () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tick();
    h.coach.send("I don't like that");
    expect(h.payloads, isEmpty);
    expect(h.coach.pendingAdjustment, isNotNull);
    expect(
        h.coach.messages.last.text, 'Which meal would you like me to adjust?');
  });
  final selectedPlan = MealPlanPreview.fromJson(fishPlan('cod'), id: 'current');
  for (final ids in [
    [],
    ['unknown'],
    ['old-3'],
    ['current-3', 'current-3'],
    [' current-3 '],
    ['current-0', 'current-1', 'current-2', 'current-3', 'extra']
  ]) {
    test('client rejects invalid selected IDs: $ids', () {
      expect(
          () => MealTargetSelection.fromJson(
              {'schemaVersion': 1, 'targetMealIds': ids}, selectedPlan),
          throwsFormatException);
    });
  }
  test('semantic metadata cannot authorize an unrelated replacement', () async {
    final raw = replacementsFor(selectedPlan, targets: {'current-0'});
    final service = FirebaseMealPlanAdjustmentService(
        prepare: () async {},
        transport: (_) async => {
              ...raw,
              'targetMealIds': ['current-3']
            });
    final before = jsonEncode(selectedPlan.toJson());
    await expectLater(
        service.adjust(selectedPlan, "I don't like fish", localId: 'updated'),
        throwsA(isA<CoachFailure>()));
    expect(jsonEncode(selectedPlan.toJson()), before);
  });
  for (final outcome in ['retry', 'cancel', 'exhaust']) {
    testWidgets(
        'semantic $outcome is atomic and retains current cards until success',
        (tester) async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed(fixture: fishPlan('cod'));
      await tester.pump();
      final old = h.coach.currentPlan!;
      h.coach.send("I don't like fish");
      await tester.pump();
      if (outcome == 'cancel') {
        h.coach.cancel();
        h.pending.single.complete(semanticReplacement(old));
        await tester.pump();
        expect(h.coach.currentPlan, same(old));
      } else {
        for (var i = 0; i < (outcome == 'exhaust' ? 3 : 1); i++) {
          h.pending[i].completeError(FirebaseFunctionsException(
              code: 'unavailable', message: 'Temporary'));
          await tester.pump();
          expect(h.coach.currentPlan, same(old));
          if (i < 2 && outcome == 'exhaust' || outcome == 'retry') {
            await tester.pump(Duration(milliseconds: i == 0 ? 900 : 1800));
          }
        }
        if (outcome == 'retry') {
          expect(h.payloads.last, h.payloads.first);
          h.pending.last.complete(semanticReplacement(old));
          await tester.pump();
          expect(h.coach.currentPlan, isNot(same(old)));
        }
      }
      expect(h.coach.messages.where((m) => m.plan != null).length, 1);
      await tester.pump(const Duration(minutes: 3));
      expect(
          h.pending.length,
          outcome == 'cancel'
              ? 1
              : outcome == 'retry'
                  ? 2
                  : 3);
    });
  }
  testWidgets(
      'fish adjustment renders one current card set and current actions',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: fishPlan('cod'));
    await tester.pump();
    final old = h.coach.currentPlan!;
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    h.coach.send("I don't like fish");
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(find.byType(AnimatedCoachStatus), findsOneWidget);
    expect(find.text('Updating your meal plan…'), findsOneWidget);
    h.pending.single.complete(semanticReplacement(old));
    await tester.pumpAndSettle();
    expect(find.byType(MealPlanReview, skipOffstage: false), findsOneWidget);
    expect(tester.widget<MealPlanReview>(find.byType(MealPlanReview)).plan,
        same(h.coach.currentPlan));
    await tester.scrollUntilVisible(find.text('Save Meal Plan'), 250,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Adjust Plan'), findsOneWidget);
    expect(find.text('Save Meal Plan'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  const workout = 'I workout from 7 pm to 8 pm and get home around 8:30';
  testWidgets(
      'multi-time workout returns structured cards with exactly the same food and totals',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    final raw = adjustmentFixture();
    raw['meals'][3]['time'] = '19:00';
    h.seed(fixture: raw);
    await tester.pump();
    final old = h.coach.currentPlan!;
    final before = jsonEncode(old.toJson());
    final resolved = resolveMealSchedule(workout, old);
    expect(resolved.event!.toJson(), {
      'type': 'workout',
      'startTime': '19:00',
      'endTime': '20:00',
      'availableAfterTime': '20:30'
    });
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    h.coach.send(workout);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(h.coach.scheduling, isTrue);
    expect(h.payloads.single['kind'], 'schedule');
    expect(h.client.prompts, isEmpty);
    for (var i = 0; i < 3; i++) {
      expect(find.text(PlanningStatus.scheduleMessages[i]), findsOneWidget);
      if (i < 2) {
        await tester.pump(const Duration(seconds: 5));
        await tester.pump(const Duration(milliseconds: 230));
      }
    }
    h.pending.single
        .complete(timePatch(old, {'snack': '17:30', 'dinner': '20:30'}));
    await tester.pumpAndSettle();
    final current = h.coach.currentPlan!;
    expect(current.meals[0], same(old.meals[0]));
    expect(current.meals[1], same(old.meals[1]));
    for (var i = 2; i < 4; i++) {
      expect(current.meals[i].toJson(),
          {...old.meals[i].toJson(), 'time': i == 2 ? '17:30' : '20:30'});
      expect(current.meals[i].ingredients, same(old.meals[i].ingredients));
      expect(current.meals[i].instructions, same(old.meals[i].instructions));
      expect(current.meals[i].nutrition, same(old.meals[i].nutrition));
    }
    expect(current.totals, old.totals);
    expect(jsonEncode(old.toJson()), before);
    expect(h.coach.messages.where((m) => m.plan != null).single.plan,
        same(current));
    expect(find.byType(MealPlanReview, skipOffstage: false), findsOneWidget);
    expect(find.byType(CoachResponseText), findsNothing);
    await tester.scrollUntilVisible(find.text('Save Meal Plan'), 250,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Adjust Plan'), findsOneWidget);
    expect(find.text('Save Meal Plan'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final message in [
    'I have class from 6:30 pm to 8 pm',
    'I work from 4 pm to 9 pm and get home at 9:30'
  ]) {
    test('$message retimes only conflicting dinner', () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tick();
      final old = h.coach.currentPlan!;
      h.coach.send(message);
      await tick();
      expect(h.coach.scheduling, isTrue);
      final time = message.contains('class') ? '20:00' : '21:30';
      h.pending.single.complete(timePatch(old, {'dinner': time}));
      await tick();
      for (var i = 0; i < 3; i++) {
        expect(h.coach.currentPlan!.meals[i], same(old.meals[i]));
      }
      expect(h.coach.currentPlan!.totals, old.totals);
    });
  }
}
