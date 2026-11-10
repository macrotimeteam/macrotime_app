import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_meal_plan_adjustment_service.dart';
import 'package:macro_time/features/ai_coach/services/meal_adjustment_intent.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'coach_test.dart' show FakeClient, tick;
import 'meal_plan_controller_test.dart' show FakeMealPlans;

Map<String, dynamic> adjustmentFixture() =>
    jsonDecode(File('test/features/ai_coach/fixtures/meal_plan_adjustment.json')
        .readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> replacementsFor(MealPlanPreview plan,
        {Set<String>? targets}) =>
    {
      'schemaVersion': 1,
      'replacements': [
        for (final meal in plan.meals)
          if ((targets ?? {plan.meals.last.id}).contains(meal.id))
            {
              'mealId': meal.id,
              'meal': {
                ...meal.toJson(),
                'name': 'Roasted chicken with quinoa',
                'ingredients': [
                  {'name': 'chicken', 'amount': 150, 'unit': 'g'},
                  {'name': 'quinoa', 'amount': 100, 'unit': 'g'},
                ],
              },
            },
      ],
    };

/// Real production parser/transport adapter with only Firebase IO replaced.
class AdjustmentHarness {
  AdjustmentHarness({Duration attemptTimeout = const Duration(seconds: 40)}) {
    coach = CoachController(client,
        mealPlanService: plans,
        planAttemptTimeout: attemptTimeout,
        mealPlanAdjustmentService: FirebaseMealPlanAdjustmentService(
          prepare: () async {},
          transport: (data) {
            payloads.add(data);
            final result = Completer<Object?>();
            pending.add(result);
            return result.future;
          },
        ));
  }
  final client = FakeClient();
  final plans = FakeMealPlans();
  final payloads = <Map<String, Object?>>[];
  final pending = <Completer<Object?>>[];
  late final CoachController coach;
  void seed({Map<String, dynamic>? fixture}) {
    coach.send('Plan my meals tomorrow');
    plans.pending.single.complete(MealPlanPreview.fromJson(
        fixture ?? adjustmentFixture(),
        id: plans.requests.single.localId));
  }
}

void main() {
  final fixture = MealPlanPreview.fromJson(adjustmentFixture(), id: 'original');
  for (final entry in {
    "I don't like salmon": [3],
    'Replace the salmon': [3],
    'Make dinner vegetarian': [3],
    'Make breakfast savory': [0],
    "I don't want yogurt": [2],
    'Make lunch higher protein': [1],
    'Make dinner lower calorie': [3],
    'Change the snack': [2],
    'Replace lunch with chicken': [1],
    'Make breakfast savory and dinner vegetarian': [0, 3],
  }.entries) {
    test('contextual adjustment with narrow targets: ${entry.key}', () {
      expect(isMealPlanAdjustment(entry.key, fixture), isTrue);
      expect(isMealPlanAdjustment(entry.key, null), isFalse);
      expect(mealAdjustmentTargets(entry.key, fixture),
          entry.value.map((i) => fixture.meals[i].id).toSet());
    });
  }
  for (final text in [
    'How much protein is in salmon?',
    'Are walnuts healthy?',
    'How many calories are in yogurt?',
    'What is fiber?'
  ]) {
    test('$text remains normal chat with a current plan', () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tick();
      final old = h.coach.currentPlan;
      h.coach.send(text);
      await tick();
      expect(h.client.prompts, [text]);
      expect(h.payloads, isEmpty);
      expect(h.coach.currentPlan, same(old));
    });
  }
  test(
      'new current version keeps breakfast/lunch/snack object identity and old history',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    expect(h.coach.currentPlan, isNull);
    h.seed();
    await tick();
    final original = h.coach.currentPlan!;
    final before = jsonEncode(original.toJson(includeMealIds: true));
    h.coach.send("I don't like salmon");
    await tick();
    expect(h.coach.adjusting, isTrue);
    expect(h.coach.currentPlan, same(original));
    expect(h.payloads.single.keys.toSet(),
        {'schemaVersion', 'message', 'currentPlan'});
    expect(h.payloads.single['currentPlan'],
        original.toJson(includeMealIds: true));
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
        [original, current]);
    expect(h.client.prompts, isEmpty);
    expect(h.coach.error, isNull);
    expect(() => current.meals.clear(), throwsUnsupportedError);
  });
  test('multiple salmon meals are replaced, including an ingredient-only match',
      () {
    final raw = adjustmentFixture();
    raw['meals'][1]['ingredients'][0]['name'] = 'smoked salmon';
    final plan = MealPlanPreview.fromJson(raw, id: 'multi');
    final targets = mealAdjustmentTargets("I don't like salmon", plan);
    expect(targets, {'multi-1', 'multi-3'});
    final updated = plan.applyReplacements(
        replacementsFor(plan, targets: targets),
        newId: 'updated',
        targetIds: targets);
    expect(updated.meals[0], same(plan.meals[0]));
    expect(updated.meals[2], same(plan.meals[2]));
    expect(updated.meals[1].name, 'Roasted chicken with quinoa');
    expect(updated.meals[3].name, 'Roasted chicken with quinoa');
  });
  final invalid = <String, void Function(Map<String, dynamic>)>{
    'version': (r) => r['schemaVersion'] = 2,
    'empty': (r) => r['replacements'] = [],
    'unknown ID': (r) => r['replacements'][0]['mealId'] = 'unknown',
    'unrelated ID': (r) => r['replacements'][0]['mealId'] = 'original-0',
    'duplicate': (r) => r['replacements'].add(r['replacements'][0]),
    'too many': (r) =>
        r['replacements'] = List.filled(13, r['replacements'][0]),
    'missing macro': (r) =>
        r['replacements'][0]['meal']['nutrition'] = {'calories': 200},
    'infinite': (r) => r['replacements'][0]['meal']
        ['nutrition'] = {'calories': double.infinity},
    'negative': (r) =>
        r['replacements'][0]['meal']['nutrition'] = {'calories': -1},
    'ingredients': (r) => r['replacements'][0]['meal']['ingredients'] = [],
    'instructions': (r) =>
        r['replacements'][0]['meal']['instructions'] = List.filled(21, 'Step'),
    'date': (r) => r['replacements'][0]['meal']['date'] = '2026-02-30',
    'time': (r) => r['replacements'][0]['meal']['time'] = '24:00',
    'slot': (r) => r['replacements'][0]['meal']['slot'] = 'brunch',
    'schedule': (r) => r['replacements'][0]['meal']['slot'] = 'lunch',
    'oversize': (r) => r['extra'] = 'x' * 128001,
  };
  for (final entry in invalid.entries) {
    test('replacement validation rejects ${entry.key} atomically', () {
      final raw = replacementsFor(fixture);
      entry.value(raw);
      expect(
          () => fixture
              .applyReplacements(raw, newId: 'new', targetIds: {'original-3'}),
          throwsFormatException);
      expect(fixture.meals.last.name, contains('Salmon'));
    });
  }
  test('partial multi-target batch and same version are rejected', () {
    expect(
        () => fixture.applyReplacements(replacementsFor(fixture),
            newId: 'new', targetIds: {'original-1', 'original-3'}),
        throwsFormatException);
    expect(
        () => fixture.applyReplacements(replacementsFor(fixture),
            newId: fixture.id, targetIds: {'original-3'}),
        throwsFormatException);
  });
  for (final text in ['Make it healthier', "I don't like tofu"]) {
    test('unclear target gets clarification without replacing anything: $text',
        () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tick();
      final old = h.coach.currentPlan;
      h.coach.send(text);
      expect(h.coach.busy, isFalse);
      expect(h.coach.error, isNull);
      expect(h.coach.messages.last.text,
          'Which meal would you like me to adjust?');
      expect(h.coach.currentPlan, same(old));
      expect(h.payloads, isEmpty);
      expect(h.client.prompts, isEmpty);
    });
  }
  testWidgets(
      'transient retry reuses current plan and creates one updated version',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tester.pump();
    final old = h.coach.currentPlan!;
    h.coach.send("I don't like salmon");
    await tester.pump();
    h.pending[0].completeError(
        FirebaseFunctionsException(code: 'unavailable', message: 'private'));
    await tester.pump();
    expect(h.coach.currentPlan, same(old));
    expect(h.coach.planningRecovery, 1);
    await tester.pump(const Duration(milliseconds: 900));
    expect(h.payloads[1], h.payloads[0]);
    h.pending[1].complete(replacementsFor(old));
    await tester.pump();
    expect(h.coach.messages.length, 4);
    expect(h.coach.messages.where((m) => m.plan != null).length, 2);
    expect(h.coach.error, isNull);
    await tester.pump(const Duration(minutes: 3));
    expect(h.pending.length, 2);
  });
  testWidgets(
      'three failures keep old plan; manual retry reuses original request',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tester.pump();
    final old = h.coach.currentPlan!;
    h.coach.send("I don't like salmon");
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      h.pending[i].completeError(
          FirebaseFunctionsException(code: 'internal', message: 'Temporary'));
      await tester.pump();
      if (i < 2) await tester.pump(Duration(milliseconds: i == 0 ? 900 : 1800));
    }
    expect(h.coach.currentPlan, same(old));
    expect(
        h.coach.messages
            .where((m) => m.state == CoachMessageState.failed)
            .length,
        1);
    expect(h.coach.messages.length, 4);
    h.coach.retry();
    await tester.pump();
    expect(h.payloads[3], h.payloads[0]);
    h.pending[3].complete(replacementsFor(old));
    await tester.pump();
    expect(h.coach.currentPlan, isNot(same(old)));
    expect(h.coach.messages.length, 4);
  });
  for (final code in [
    'unauthenticated',
    'permission-denied',
    'invalid-argument',
    'cancelled',
    'not-found',
    'resource-exhausted',
    'failed-precondition'
  ]) {
    testWidgets('$code adjustment does not retry or alter current plan',
        (tester) async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tester.pump();
      final old = h.coach.currentPlan;
      h.coach.send('Make dinner vegetarian');
      await tester.pump();
      h.pending.single.completeError(
          FirebaseFunctionsException(code: code, message: 'private sentinel'));
      await tester.pump();
      await tester.pump(const Duration(minutes: 3));
      expect(h.pending.length, 1);
      expect(h.coach.currentPlan, same(old));
      expect(h.coach.error, isNot(contains('sentinel')));
    });
  }
  for (final duringBackoff in [false, true]) {
    testWidgets(
        'cancel during ${duringBackoff ? 'backoff' : 'request'} ignores late results and keeps current',
        (tester) async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tester.pump();
      final old = h.coach.currentPlan!;
      h.coach.send('Make dinner vegetarian');
      await tester.pump();
      if (duringBackoff) {
        h.pending.single
            .completeError(const CoachFailure('Temporary', retryable: true));
        await tester.pump();
      }
      h.coach.cancel();
      await tester.pump();
      if (!duringBackoff) h.pending.single.complete(replacementsFor(old));
      await tester.pump(const Duration(minutes: 3));
      expect(h.coach.currentPlan, same(old));
      expect(h.pending.length, 1);
      expect(h.coach.messages.last.plan, isNull);
    });
  }
  testWidgets(
      'attempt timeout ignores stale completion; next attempt alone commits',
      (tester) async {
    final h = AdjustmentHarness(attemptTimeout: const Duration(seconds: 2));
    addTearDown(h.coach.dispose);
    h.seed();
    await tester.pump();
    final old = h.coach.currentPlan!;
    h.coach.send('Make dinner vegetarian');
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    h.pending[0].complete(replacementsFor(old));
    await tester.pump();
    expect(h.coach.currentPlan, same(old));
    await tester.pump(const Duration(milliseconds: 900));
    h.pending[1].complete(replacementsFor(old));
    await tester.pump();
    expect(h.coach.currentPlan!.meals.last.name, 'Roasted chicken with quinoa');
    expect(h.coach.messages.where((m) => m.plan != null).length, 2);
  });
  test('explicit new plan after review remains new generation', () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tick();
    h.coach.send('Make me a meal plan for tomorrow');
    expect(h.plans.requests.length, 2);
    expect(h.coach.adjusting, isFalse);
    expect(h.payloads, isEmpty);
  });
  test('cancellation while preparing never dispatches callable', () async {
    final prepared = Completer<void>(), token = MealPlanCancellation();
    final service = FirebaseMealPlanAdjustmentService(
        prepare: () => prepared.future,
        transport: (_) async => fail('cancelled work must not dispatch'));
    final result = service.adjust(fixture, 'Replace the salmon',
        localId: 'new', cancellation: token);
    final assertion = expectLater(result, throwsA(isA<CoachFailure>()));
    token.cancel();
    prepared.complete();
    await assertion;
  });
}
