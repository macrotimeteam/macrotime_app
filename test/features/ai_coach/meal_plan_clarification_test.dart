import 'dart:convert';
import 'dart:io';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/services/meal_adjustment_intent.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import 'package:macro_time/features/ai_coach/widgets/planning_status.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show tick;
import 'meal_plan_adjustment_test.dart'
    show AdjustmentHarness, adjustmentFixture, replacementsFor;
import 'meal_planning_presentation_test.dart' show host;

Map<String, dynamic> codPlanFixture() {
  final raw = adjustmentFixture();
  raw['meals'][3]['name'] = 'Baked Cod with Asparagus and Brown Rice';
  raw['meals'][3]['ingredients'] = [
    {'name': 'cod', 'amount': 150, 'unit': 'g'},
    {'name': 'asparagus', 'amount': 100, 'unit': 'g'},
    {'name': 'brown rice', 'amount': 150, 'unit': 'g'},
  ];
  raw['meals'][3]['instructions'] = [
    'Bake the cod and asparagus until cooked.',
    'Serve with cooked brown rice.'
  ];
  return raw;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  final matchingCases = jsonDecode(
      File('test/features/ai_coach/fixtures/meal_plan_clarification_cases.json')
          .readAsStringSync()) as List;
  for (final entry in matchingCases) {
    test('shared clarification matching: ${entry['input']}', () {
      final plan = MealPlanPreview.fromJson(codPlanFixture(), id: 'cod-plan');
      final targets = mealAdjustmentTargets("Replace the fish", plan,
          clarification: entry['input'] as String);
      expect(
          targets,
          plan.meals
              .where((m) => (entry['slots'] as List).contains(m.slot))
              .map((m) => m.id)
              .toSet());
    });
  }
  test(
      'ambiguous edit stores original request and base after showing clarification',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: codPlanFixture());
    await tick();
    final original = h.coach.currentPlan!;
    h.coach.send("Replace the fish");
    expect(
        h.coach.messages.last.text, 'Which meal would you like me to adjust?');
    expect(h.coach.messages.last.state, CoachMessageState.complete);
    expect(h.coach.pendingAdjustment!.originalRequest, "Replace the fish");
    expect(h.coach.pendingAdjustment!.basePlan, same(original));
    expect(h.coach.currentPlan, same(original));
    expect(h.coach.busy, isFalse);
    expect(h.coach.error, isNull);
    await tick();
    expect(h.coach.pendingAdjustment, isNotNull);
    expect(h.client.prompts, isEmpty);
    expect(h.pending, isEmpty);
  });
  for (final clarification in [
    'dinner',
    'cod',
    'black cod',
    'the cod dinner',
    'what about dinner'
  ]) {
    test(
        '$clarification continues original edit and creates only one new structured plan',
        () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed(fixture: codPlanFixture());
      await tick();
      final original = h.coach.currentPlan!;
      final before = jsonEncode(original.toJson(includeMealIds: true));
      h.coach.send("Replace the fish");
      h.coach.send(clarification);
      await tick();
      expect(h.coach.adjusting, isTrue);
      expect(h.coach.status, 'Updating your meal plan…');
      expect(h.coach.currentPlan, same(original));
      expect(h.payloads.single, {
        'schemaVersion': 1,
        'message': "Replace the fish",
        'clarification': clarification,
        'currentPlan': original.toJson(includeMealIds: true),
      });
      expect(h.client.prompts, isEmpty);
      h.pending.single.complete(replacementsFor(original));
      await tick();
      final current = h.coach.currentPlan!;
      expect(current.id, isNot(original.id));
      for (var i = 0; i < 3; i++) {
        expect(current.meals[i], same(original.meals[i]));
        expect(current.meals[i].toJson(), original.meals[i].toJson());
      }
      expect(current.meals.last.name, 'Roasted chicken with quinoa');
      expect(current.meals.last.id, isNot(original.meals.last.id));
      expect(jsonEncode(original.toJson(includeMealIds: true)), before);
      expect(h.coach.messages.where((m) => m.plan != null).map((m) => m.plan),
          [current]);
      expect(h.coach.messages.length, 5);
      expect(h.coach.pendingAdjustment, isNull);
    });
  }
  test('repeated unresolved replies ask again and retain the ORIGINAL request',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: codPlanFixture());
    await tick();
    final original = h.coach.currentPlan!;
    h.coach.send("Replace the fish");
    for (final reply in ['my meal', 'tofu', 'cod or chicken']) {
      h.coach.send(reply);
      expect(h.coach.messages.last.text,
          'Which meal would you like me to adjust?');
      expect(h.coach.pendingAdjustment!.originalRequest, "Replace the fish");
      expect(h.coach.pendingAdjustment!.basePlan, same(original));
      expect(h.coach.currentPlan, same(original));
    }
    expect(h.client.prompts, isEmpty);
    expect(h.pending, isEmpty);
    h.coach.send('black cod');
    await tick();
    expect(h.payloads.single['message'], "Replace the fish");
    expect(h.payloads.single['clarification'], 'black cod');
    h.pending.single.complete(replacementsFor(original));
    await tick();
    expect(h.coach.currentPlan!.meals.last.name, 'Roasted chicken with quinoa');
  });
  test(
      'one meal vegetarian + lunch preserves original constraint and targets only lunch',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: codPlanFixture());
    await tick();
    final old = h.coach.currentPlan!;
    h.coach.send('Make one meal vegetarian');
    expect(h.coach.pendingAdjustment, isNotNull);
    h.coach.send('lunch');
    await tick();
    expect(h.payloads.single['message'], 'Make one meal vegetarian');
    final result = replacementsFor(old, targets: {old.meals[1].id});
    result['replacements'][0]['meal']['name'] = 'Chickpea and quinoa salad';
    result['replacements'][0]['meal']['ingredients'] = [
      {'name': 'chickpeas', 'amount': 200, 'unit': 'g'}
    ];
    h.pending.single.complete(result);
    await tick();
    for (final i in [0, 2, 3]) {
      expect(h.coach.currentPlan!.meals[i], same(old.meals[i]));
    }
    expect(h.coach.currentPlan!.meals[1].name, 'Chickpea and quinoa salad');
  });
  test('food exclusion stays intact when user clarifies by snack slot',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: codPlanFixture());
    await tick();
    h.coach.send("I don't want dairy");
    await tick();
    h.pending.single.complete({'schemaVersion': 1, 'needsClarification': true});
    await tick();
    h.coach.send('the snack');
    await tick();
    expect(h.payloads.last['message'], "I don't want dairy");
    expect(h.payloads.last['clarification'], 'the snack');
    expect(h.client.prompts, isEmpty);
    final old = h.coach.currentPlan!;
    h.pending.last.complete(replacementsFor(old, targets: {old.meals[2].id}));
    await tick();
  });
  for (final text in [
    'never mind',
    'cancel that',
    'forget it',
    'Never mind, please.'
  ]) {
    test('$text abandons pending adjustment without chat or plan changes',
        () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed(fixture: codPlanFixture());
      await tick();
      final old = h.coach.currentPlan;
      h.coach.send("Replace the fish");
      h.coach.send(text);
      expect(h.coach.pendingAdjustment, isNull);
      expect(h.coach.currentPlan, same(old));
      expect(h.client.prompts, isEmpty);
      expect(h.pending, isEmpty);
      expect(h.coach.messages.last.text, 'Okay, your meal plan is unchanged.');
      h.coach.send('black cod');
      await tick();
      expect(h.client.prompts, ['black cod']);
    });
  }
  for (final question in [
    'How much protein is in chicken?',
    'Are walnuts healthy?',
    'How many calories are in yogurt?',
    'What is fiber?',
    'Is it healthy to eat cod every day?',
    'How about the protein in chicken?'
  ]) {
    test('$question clears pending state before normal chat', () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed(fixture: codPlanFixture());
      await tick();
      final old = h.coach.currentPlan;
      h.coach.send("Replace the fish");
      h.coach.send(question);
      await tick();
      expect(h.coach.pendingAdjustment, isNull);
      expect(h.coach.currentPlan, same(old));
      expect(h.client.prompts, [question]);
      expect(h.pending, isEmpty);
    });
  }
  test(
      'new full plan clears pending immediately and never revives it on failure',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: codPlanFixture());
    await tick();
    final old = h.coach.currentPlan;
    h.coach.send("Replace the fish");
    h.coach.send('Plan my meals tomorrow');
    expect(h.coach.pendingAdjustment, isNull);
    expect(h.coach.adjusting, isFalse);
    expect(h.plans.requests.length, 2);
    h.plans.pending[1].completeError(StateError('failure'));
    await tick();
    expect(h.coach.pendingAdjustment, isNull);
    expect(h.coach.currentPlan, same(old));
  });
  test(
      'explicit cancel while waiting clears clarification without creating a failed turn',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: codPlanFixture());
    await tick();
    final old = h.coach.currentPlan;
    h.coach.send("Replace the fish");
    h.coach.cancel();
    expect(h.coach.pendingAdjustment, isNull);
    expect(h.coach.currentPlan, same(old));
    expect(h.coach.error, isNull);
    expect(h.coach.messages.last.state, CoachMessageState.complete);
  });
  for (final cancel in [false, true]) {
    testWidgets(
        '${cancel ? 'cancelled' : 'failed'} accepted clarification keeps current plan',
        (tester) async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed(fixture: codPlanFixture());
      await tester.pump();
      final old = h.coach.currentPlan!;
      h.coach.send("Replace the fish");
      h.coach.send('black cod');
      await tester.pump();
      if (cancel) {
        h.coach.cancel();
        h.pending.single.complete(replacementsFor(old));
      } else {
        h.pending.single.completeError(FirebaseFunctionsException(
            code: 'permission-denied', message: 'private'));
      }
      await tester.pump();
      await tester.pump(const Duration(minutes: 3));
      expect(h.coach.currentPlan, same(old));
      expect(h.coach.messages.last.plan, isNull);
      expect(h.coach.pendingAdjustment, isNull);
      expect(h.pending.length, 1);
    });
  }
  testWidgets(
      'automatic and manual retries retain original edit, clarification and base plan',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: codPlanFixture());
    await tester.pump();
    final old = h.coach.currentPlan!;
    h.coach.send("Replace the fish");
    h.coach.send('black cod');
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      h.pending[i].completeError(FirebaseFunctionsException(
          code: 'unavailable', message: 'Temporary'));
      await tester.pump();
      if (i < 2) await tester.pump(Duration(milliseconds: i == 0 ? 900 : 1800));
    }
    expect(h.coach.currentPlan, same(old));
    h.coach.retry();
    await tester.pump();
    expect(h.payloads.length, 4);
    for (final payload in h.payloads) {
      expect(payload, h.payloads.first);
    }
    h.pending[3].complete(replacementsFor(old));
    await tester.pump();
    expect(h.coach.messages.length, 5);
    expect(h.coach.messages.where((m) => m.plan != null).length, 1);
    expect(h.coach.pendingAdjustment, isNull);
  });
  test(
      'conflicting equal token matches ask again instead of choosing unrelated meals',
      () {
    final raw = codPlanFixture();
    raw['meals'][0]['name'] = 'Black bean breakfast';
    final plan = MealPlanPreview.fromJson(raw, id: 'conflict');
    expect(mealClarificationTargets('black cod', plan), isEmpty);
    expect(mealClarificationTargets('cod dinner', plan), {'conflict-3'});
  });
  test('the same distinctive food in multiple meals can resolve them together',
      () {
    final raw = codPlanFixture();
    raw['meals'][1]['ingredients'][0]['name'] = 'cod';
    final plan = MealPlanPreview.fromJson(raw, id: 'multiple');
    expect(mealClarificationTargets('cod', plan), {'multiple-1', 'multiple-3'});
  });
  testWidgets(
      'fish clarification renders updated cards, adjustment status and only current actions',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: codPlanFixture());
    await tester.pump();
    final old = h.coach.currentPlan!;
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    await tester.enterText(find.byType(TextField), "Replace the fish");
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    await tester.pump();
    expect(
        find.text('Which meal would you like me to adjust?'), findsOneWidget);
    expect(h.coach.pendingAdjustment, isNotNull);
    await tester.enterText(find.byType(TextField), 'black cod');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Updating your meal plan…'), findsOneWidget);
    expect(find.text('•••'), findsNothing);
    expect(h.client.prompts, isEmpty);
    h.pending.single.complete(replacementsFor(old));
    await tester.pumpAndSettle();
    final reviews = tester
        .widgetList<MealPlanReview>(
            find.byType(MealPlanReview, skipOffstage: false))
        .toList();
    expect(reviews.length, 1);
    expect(reviews.where((r) => r.plan.id == old.id), isEmpty);
    expect(
        reviews
            .singleWhere((r) => r.plan.id == h.coach.currentPlan!.id)
            .showActions,
        isTrue);
    expect(find.textContaining('Meal preview:'), findsNothing);
    expect(find.byType(PlanningStatus), findsNothing);
    await tester.ensureVisible(find.text('Save Meal Plan'));
    await tester.pump();
    expect(find.text('Save Meal Plan'), findsOneWidget);
    expect(find.text('Adjust Plan'), findsOneWidget);
    expect(find.text('Roasted chicken with quinoa'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('leaving the Coach clears a waiting clarification',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed(fixture: codPlanFixture());
    await tester.pump();
    final old = h.coach.currentPlan;
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    h.coach.send("Replace the fish");
    await tester.pump();
    await tester.pumpWidget(
        host(AiCoachScreen(controller: h.coach, active: false), disable: true));
    expect(h.coach.pendingAdjustment, isNull);
    expect(h.coach.currentPlan, same(old));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
