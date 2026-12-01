import 'dart:async';
import 'dart:convert';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/coach_turn_service.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_failures.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import 'package:macro_time/features/ai_coach/widgets/planning_status.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show FakeClient, tick;
import 'meal_plan_adjustment_test.dart' show adjustmentFixture;
import 'meal_planning_presentation_test.dart' show host;

Map<String, Object?> toolPlan() {
  final plan = adjustmentFixture();
  for (var i = 0; i < (plan['meals'] as List).length; i++) {
    (plan['meals'] as List)[i]['id'] = 'meal-$i';
  }
  return plan;
}

Map<String, Object?> response(Map<String, Object?> request,
        {Map<String, Object?>? plan,
        String tool = 'replace_plan',
        String message = 'Created your meal plan.',
        String kind = 'complete',
        bool discard = false,
        List<String> focus = const []}) =>
    {
      'schemaVersion': 1,
      'requestId': request['requestId'],
      'baseVersion': (request['current'] as Map?)?['versionId'],
      'message': message,
      'kind': kind,
      'planChanged': plan != null || discard,
      'plan': plan,
      'goals': MealPlanningGoals.temporaryDefaults.toJson(),
      'temporaryGoals': true,
      'focusMealIds': focus,
      'receipts': kind == 'complete'
          ? [
              {'id': 'action-0', 'tool': tool}
            ]
          : [],
    };

class ToolHarness {
  ToolHarness() {
    coach = CoachController(client,
        turnService: FirebaseCoachTurnService(
            prepare: () async {},
            ownerId: () => owner,
            transport: (request) {
              payloads.add(request);
              final completer = Completer<Object?>();
              pending.add(completer);
              return completer.future;
            }));
  }
  final client = FakeClient();
  String? owner = 'owner';
  final payloads = <Map<String, Object?>>[];
  final pending = <Completer<Object?>>[];
  late final CoachController coach;
  Future<void> seed() async {
    coach.send('Plan my meals tomorrow');
    expect(coach.selectPlanningMode(PlanningMode.free), isTrue);
    await tick();
    pending.single.complete(response(payloads.single, plan: toolPlan()));
    await tick();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  test('generic invalid argument never becomes a meal-target failure', () {
    final failure = mealPlanFirebaseFailure(FirebaseFunctionsException(
        code: 'invalid-argument', message: 'private backend validation'));
    expect(failure.reason, CoachFailureReason.unknown);
    expect(failure.message, isNot(contains('which meal')));
    expect(failure.message, isNot(contains('private')));
    final targeted = mealPlanFirebaseFailure(FirebaseFunctionsException(
        code: 'invalid-argument',
        message: 'private',
        details: const {'reason': 'semantic-target-invalid'}));
    expect(targeted.reason, CoachFailureReason.semanticTarget);
  });
  test('Coach lookup limit shows a bounded retry time', () {
    final failure = mealPlanFirebaseFailure(FirebaseFunctionsException(
      code: 'resource-exhausted',
      message: 'server quota response',
      details: const {'reason': 'coach-search-limit', 'retryAfterMinutes': 1},
    ));
    expect(failure.message,
        'Coach reached its hourly food lookup limit. Try again in 1 minute.');
    expect(failure.retryable, isFalse);
    final invalid = mealPlanFirebaseFailure(FirebaseFunctionsException(
      code: 'resource-exhausted',
      message: 'server quota response',
      details: const {'reason': 'coach-search-limit', 'retryAfterMinutes': 61},
    ));
    expect(invalid.message, 'Coach is busy. Please try again later.');
  });
  test('old backend rejects a selected mode with a clear service error',
      () async {
    final service = FirebaseCoachTurnService(
        prepare: () async {},
        ownerId: () => 'owner',
        transport: (_) async => throw FirebaseFunctionsException(
            code: 'invalid-argument', message: 'private old backend response'));
    await expectLater(
        service.run(const {'planningMode': 'free'}, null),
        throwsA(isA<CoachFailure>()
            .having((failure) => failure.reason, 'reason',
                CoachFailureReason.unavailable)
            .having((failure) => failure.message, 'message',
                contains('service could not accept this planning choice'))
            .having((failure) => failure.message, 'safe',
                isNot(contains('private')))));
  });
  test('a restaurant meal report routes to Coach instead of a planning choice',
      () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    const report = 'I actually already ate in n out for lunch can you adjust '
        'my meal plan around that?';
    expect(h.coach.send(report), isTrue);
    await tick();
    expect(h.coach.planningChoice, isNull);
    expect(h.payloads.single['message'], report);

    const question =
        'What did you order at In-N-Out? Include any sides or drinks you had.';
    h.pending.single.complete(
        response(h.payloads.single, kind: 'clarification', message: question));
    await tick();
    expect(h.coach.messages.last.text, question);
    expect(h.coach.send('A Double-Double'), isTrue);
    await tick();
    expect(h.payloads.last['message'], 'A Double-Double');
    expect(h.payloads.last['history'], [
      {'role': 'user', 'text': report},
      {'role': 'assistant', 'text': question},
    ]);
    h.pending.last.complete(
        response(h.payloads.last, kind: 'conversation', message: 'Thanks.'));
    await tick();
  });

  testWidgets('first message plan my meals today shows buttons before backend',
      (tester) async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    expect(h.coach.send('plan my meals today'), isTrue);
    await tester.pump();
    expect(h.coach.currentPlan, isNull);
    expect(h.payloads, isEmpty);
    expect(find.text('Use Kitchen Only'), findsOneWidget);
    expect(find.text('Plan Freely'), findsOneWidget);
    expect(find.textContaining('which meal'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final message in [
    'My lunch break starts at 1:30 pm.',
    'I will actually eat lunch at 1:30 pm.',
  ]) {
    test('lunch regression uses new callable and changes only time: $message',
        () async {
      final h = ToolHarness();
      addTearDown(h.coach.dispose);
      await h.seed();
      final before = h.coach.currentPlan!;
      h.coach.send(message);
      await tick();
      expect(h.payloads.last['message'], message);
      expect(h.client.prompts, isEmpty);
      final updated = before.toJson(includeMealIds: true);
      (updated['meals'] as List)[1]['time'] = '13:30';
      h.pending.last.complete(response(h.payloads.last,
          plan: updated,
          tool: 'set_meal_times',
          message: 'Moved lunch to 1:30 PM.'));
      await tick();
      expect(h.coach.currentPlan!.meals[1].time, '13:30');
      expect(h.coach.currentPlan!.meals[1].nutrition,
          same(before.meals[1].nutrition));
      expect(h.coach.currentPlan!.meals[1].ingredients,
          same(before.meals[1].ingredients));
      for (final i in [0, 2, 3]) {
        expect(h.coach.currentPlan!.meals[i], same(before.meals[i]));
      }
      expect(h.coach.messages.last.text, 'Moved lunch to 1:30 PM.');
    });
  }
  for (final message in [
    'I want less carbs.',
    'I want fewer carbs.',
    "That's too many carbs.",
    'Make it a little lower in carbs.'
  ]) {
    test(
        'automatic portion result replaces current cards and daily totals: $message',
        () async {
      final h = ToolHarness();
      addTearDown(h.coach.dispose);
      await h.seed();
      final before = h.coach.currentPlan!;
      h.coach.send(message);
      await tick();
      expect(h.payloads.last['message'], message);
      expect(h.payloads.last['current'], isNotNull);
      expect(h.client.prompts, isEmpty);
      final updated = before.toJson(includeMealIds: true);
      (updated['meals'] as List)[1]['ingredients'][1]['amount'] = 100;
      (updated['meals'] as List)[1]['nutrition'] = {
        'calories': 367.5,
        'protein': 50.9,
        'carbs': 21.3,
        'fat': 7.32
      };
      h.pending.last.complete(response(h.payloads.last,
          plan: updated,
          tool: 'adjust_ingredient_portions',
          message:
              'Reduced the quinoa portion at lunch. Your updated plan is ready.'));
      await tick();
      expect(h.coach.currentPlan!.totals['carbs'],
          closeTo(before.totals['carbs']! - 20.7, 1e-9));
      expect(h.coach.currentPlan!.meals[1].ingredients[0].toJson(),
          before.meals[1].ingredients[0].toJson());
      for (final i in [0, 2, 3]) {
        expect(h.coach.currentPlan!.meals[i], same(before.meals[i]));
      }
      expect(h.coach.messages.where((m) => m.plan != null).length, 1);
      expect(h.coach.messages.last.text, isNot(contains('?')));
      h.coach.send('Change it back.');
      await tick();
      expect((h.payloads.last['recentPlans'] as List).first['versionId'],
          before.id);
      h.pending.last.complete(response(h.payloads.last,
          plan: before.toJson(includeMealIds: true),
          tool: 'restore_plan',
          message: 'Restored your previous plan.'));
      await tick();
      expect(h.coach.currentPlan!.toJson(includeMealIds: true),
          before.toJson(includeMealIds: true));
      expect(h.coach.messages.where((m) => m.plan != null).length, 1);
    });
  }
  test(
      'failed nutrient verification preserves cards with a meaningful safe error',
      () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await h.seed();
    final before = h.coach.currentPlan;
    h.coach.send('I want less carbs.');
    await tick();
    h.pending.last.completeError(FirebaseFunctionsException(
        code: 'failed-precondition',
        message: 'private provider detail',
        details: const {'reason': 'action-goal-not-met'}));
    await tick();
    expect(h.coach.currentPlan, same(before));
    expect(h.coach.error, contains('previous plan is unchanged'));
    expect(h.coach.error, isNot(contains('private provider')));
    expect(h.coach.error, isNot(contains('Which meal')));
  });
  for (final message in [
    'My lunch break isn’t until 2 pm',
    'lnuch @ 2 pls',
    'less carbs',
    'more protien',
    'make it healthier',
    'that one instead',
    'do the same for dinner',
    'lunch later and chicken instead of fish',
    'What is fiber?',
    'thanks!',
    'change it back'
  ]) {
    test(
        'production tool path sends flexible input to model without local routing: $message',
        () async {
      final h = ToolHarness();
      addTearDown(h.coach.dispose);
      await h.seed();
      final before = h.coach.currentPlan;
      h.coach.send(message);
      await tick();
      expect(h.payloads.last['message'], message);
      expect(h.coach.busy, isTrue);
      expect(h.client.prompts, isEmpty);
      expect(h.coach.currentPlan, same(before));
      h.pending.last.complete(response(h.payloads.last,
          kind: 'conversation', message: 'Useful answer.'));
      await tick();
      expect(h.coach.messages.last.text, 'Useful answer.');
      expect(h.coach.currentPlan, same(before));
    });
  }
  test(
      'successful time edit atomically reuses unrelated meals and retains previous versions/focus/history',
      () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await h.seed();
    final original = h.coach.currentPlan!;
    h.coach.focusMeal(original.meals[1].id);
    h.coach.send('My lunch break isn’t until 2 pm');
    await tick();
    expect(h.payloads.last['focusMealIds'], ['meal-1']);
    final updated = original.toJson(includeMealIds: true);
    (updated['meals'] as List)[1]['time'] = '14:00';
    h.pending.last.complete(response(h.payloads.last,
        plan: updated,
        tool: 'set_meal_times',
        focus: ['meal-1'],
        message: 'Moved lunch to 2 PM.'));
    await tick();
    final current = h.coach.currentPlan!;
    expect(current.meals[1].time, '14:00');
    expect(current.meals[1].id, original.meals[1].id);
    expect(current.meals[1].nutrition, same(original.meals[1].nutrition));
    for (final i in [0, 2, 3]) {
      expect(current.meals[i], same(original.meals[i]));
    }
    expect(h.coach.messages.where((m) => m.plan != null).length, 1);
    expect(original.meals[1].time, '12:30');
    h.coach.send('do the same for dinner');
    await tick();
    expect(h.payloads.last['focusMealIds'], ['meal-1']);
    expect((h.payloads.last['recentPlans'] as List).single['versionId'],
        original.id);
    expect(jsonEncode(h.payloads.last['history']),
        contains('Moved lunch to 2 PM.'));
    expect(jsonEncode(h.payloads.last['history']),
        contains('Created your meal plan.'));
    h.pending.last.complete(response(h.payloads.last,
        kind: 'clarification', message: 'What dinner time works for you?'));
    await tick();
    expect(h.coach.currentPlan, same(current));
  });
  test('food change preserves database references and validated nutrition',
      () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await h.seed();
    final before = h.coach.currentPlan!;
    h.coach.send('more protein in lunch');
    await tick();
    final updated = before.toJson(includeMealIds: true);
    (updated['meals'] as List)[1]['ingredients'] = [
      {'name': 'Chicken, cooked', 'amount': 150, 'unit': 'g', 'fdcId': 123}
    ];
    (updated['meals'] as List)[1]['nutrition'] = {
      'calories': 247.5,
      'protein': 46.5,
      'carbs': 0,
      'fat': 5.4
    };
    h.pending.last
        .complete(response(h.payloads.last, plan: updated, tool: 'edit_meals'));
    await tick();
    expect(h.coach.currentPlan!.meals[1].ingredients.single.fdcId, 123);
    expect(h.coach.currentPlan!.meals[1].nutrition['protein'], 46.5);
    expect(h.coach.currentPlan!.totals['protein'], 164.5);
    for (final i in [0, 2, 3]) {
      expect(h.coach.currentPlan!.meals[i], same(before.meals[i]));
    }
  });
  test('discard removes cards; next conversation remains available', () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await h.seed();
    h.coach.send('forget this plan please');
    await tick();
    h.pending.last.complete(response(h.payloads.last,
        discard: true, tool: 'discard_plan', message: 'Discarded the draft.'));
    await tick();
    expect(h.coach.currentPlan, isNull);
    expect(h.coach.messages.where((m) => m.plan != null), isEmpty);
    h.coach.send('tell me about fiber');
    await tick();
    expect(h.payloads.last['current'], isNull);
    h.pending.last.complete(response(h.payloads.last,
        kind: 'conversation', message: 'Fiber supports digestion.'));
    await tick();
    expect(h.coach.messages.last.text, 'Fiber supports digestion.');
  });
  test(
      'lost-response retry keeps the exact request identity and one user message',
      () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await h.seed();
    final before = h.coach.currentPlan;
    h.coach.send('log 100g chicken for lunch');
    await tick();
    final request = h.payloads.last;
    h.pending.last.completeError(FirebaseFunctionsException(
        code: 'unavailable', message: 'private provider payload'));
    await tick();
    expect(h.coach.error, isNot(contains('private provider')));
    h.coach.retry();
    await tick();
    expect(h.payloads.last, request);
    h.pending.last.complete(response(request,
        tool: 'log_food', message: 'Logged 100 g chicken for lunch.'));
    await tick();
    expect(h.coach.currentPlan, same(before));
    expect(
        h.coach.messages
            .where((m) => m.text == 'log 100g chicken for lunch')
            .length,
        1);
    expect(h.coach.messages.last.text, contains('Logged 100 g'));
  });
  test(
      'account switch clears private conversation before another plan is transmitted',
      () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await h.seed();
    h.owner = 'another-owner';
    h.coach.send('change lunch');
    await tick();
    expect(h.payloads.length, 1);
    expect(h.coach.currentPlan, isNull);
    expect(h.coach.messages.length, 1);
    expect(h.coach.messages.single.text, contains('account changed'));
    h.coach.send('hello');
    await tick();
    expect(h.payloads.last['current'], isNull);
    expect(h.payloads.last['recentPlans'], isEmpty);
    expect(h.payloads.last['history'], isEmpty);
    h.pending.last.complete(
        response(h.payloads.last, kind: 'conversation', message: 'Hello.'));
    await tick();
  });
  test('account switch during an action discards the old owner response',
      () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await h.seed();
    h.coach.send('modify lunch');
    await tick();
    h.owner = 'another-owner';
    h.pending.last.complete(response(h.payloads.last, plan: toolPlan()));
    await tick();
    expect(h.coach.currentPlan, isNull);
    expect(h.coach.messages.single.text, contains('account changed'));
    expect(h.coach.busy, isFalse);
  });
  test('cancelled response cannot overwrite a later retry or duplicate cards',
      () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await h.seed();
    final before = h.coach.currentPlan;
    h.coach.send('log 100g chicken');
    await tick();
    final stale = h.pending.last, request = h.payloads.last;
    h.coach.cancel();
    expect(h.coach.error, contains('may still finish'));
    h.coach.retry();
    await tick();
    stale.complete(
        response(request, tool: 'log_food', message: 'Old response.'));
    await tick();
    expect(h.coach.busy, isTrue);
    h.pending.last
        .complete(response(request, tool: 'log_food', message: 'Logged once.'));
    await tick();
    expect(h.coach.messages.last.text, 'Logged once.');
    expect(h.coach.currentPlan, same(before));
    expect(h.coach.messages.where((m) => m.plan != null).length, 1);
  });
  for (final mutate in <String, void Function(Map<String, Object?>)>{
    'stale request': (r) => r['requestId'] = 'other-request',
    'stale version': (r) => r['baseVersion'] = 'other-version',
    'no receipt': (r) => r['receipts'] = [],
    'unknown tool': (r) => r['receipts'] = [
          {'id': 'a', 'tool': 'delete_user'}
        ],
    'duplicate IDs': (r) =>
        ((r['plan'] as Map)['meals'] as List)[1]['id'] = 'meal-0',
    'bad food reference': (r) => (((r['plan'] as Map)['meals'] as List)[0]
        ['ingredients'] as List)[0]['fdcId'] = -1,
    'invented nutrient': (r) =>
        ((r['plan'] as Map)['meals'] as List)[0]['nutrition']['calories'] = -1,
    'unknown focus': (r) => r['focusMealIds'] = ['absent'],
  }.entries) {
    test(
        'invalid tool response retains the entire existing plan: ${mutate.key}',
        () async {
      final h = ToolHarness();
      addTearDown(h.coach.dispose);
      await h.seed();
      final before = h.coach.currentPlan;
      h.coach.send('modify lunch');
      await tick();
      final raw = response(h.payloads.last, plan: toolPlan());
      mutate.value(raw);
      h.pending.last.complete(raw);
      await tick();
      expect(h.coach.error, isNotNull);
      expect(h.coach.currentPlan, same(before));
      expect(h.coach.messages.where((m) => m.plan != null).length, 1);
    });
  }
  testWidgets(
      'new tool workflow displays changing status, current cards and brief confirmation at narrow width',
      (tester) async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    h.coach.send('plan tomorrow');
    expect(h.coach.selectPlanningMode(PlanningMode.free), isTrue);
    await tester.pump();
    h.pending.single.complete(response(h.payloads.single, plan: toolPlan()));
    await tester.pump();
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    await tester.enterText(
        find.byType(TextField), 'My lunch break isn’t until 2 pm');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    // Status pulses honor reduced motion, and old cards remain until success.
    expect(h.coach.busy, isTrue);
    expect(
        find.text(PlanningStatus.scheduleMessages.first, skipOffstage: false),
        findsOneWidget);
    final updated = h.coach.currentPlan!.toJson(includeMealIds: true);
    (updated['meals'] as List)[1]['time'] = '14:00';
    h.pending.last.complete(response(h.payloads.last,
        plan: updated,
        tool: 'set_meal_times',
        message: 'Moved lunch to 2 PM.'));
    await tester.pumpAndSettle();
    expect(find.byType(MealPlanReview, skipOffstage: false), findsOneWidget);
    await tester.ensureVisible(find.text('Moved lunch to 2 PM.'));
    await tester.pump();
    expect(find.text('Moved lunch to 2 PM.'), findsOneWidget);
    expect(h.coach.currentPlan!.meals[1].time, '14:00');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'carbohydrate adjustment displays one updated plan, lower totals and confirmation',
      (tester) async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    h.coach.send('plan tomorrow');
    expect(h.coach.selectPlanningMode(PlanningMode.free), isTrue);
    await tester.pump();
    h.pending.single.complete(response(h.payloads.single, plan: toolPlan()));
    await tester.pump();
    final before = h.coach.currentPlan!;
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    await tester.enterText(find.byType(TextField), 'I want less carbs.');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    expect(h.coach.currentPlan, same(before));
    final updated = before.toJson(includeMealIds: true);
    (updated['meals'] as List)[1]['ingredients'][1]['amount'] = 100;
    (updated['meals'] as List)[1]['nutrition'] = {
      'calories': 367.5,
      'protein': 50.9,
      'carbs': 21.3,
      'fat': 7.32
    };
    h.pending.last.complete(response(h.payloads.last,
        plan: updated,
        tool: 'adjust_ingredient_portions',
        message:
            'Reduced the quinoa portion at lunch. Your updated plan is ready.'));
    await tester.pumpAndSettle();
    expect(find.byType(MealPlanReview, skipOffstage: false), findsOneWidget);
    expect(h.coach.currentPlan!.totals['carbs'], closeTo(155.3, 1e-9));
    await tester.ensureVisible(find.byKey(const ValueKey('plan-total-macros')));
    await tester.pump();
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('plan-total-macros')))
            .data,
        contains('155.3C'));
    expect(find.textContaining('Which meal'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('validated cards replace verbose generation and adjustment prose',
      (tester) async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    h.coach.send('Plan my meals tomorrow');
    expect(h.coach.selectPlanningMode(PlanningMode.free), isTrue);
    await tester.pump();
    expect(find.text(PlanningStatus.messages.first), findsOneWidget);
    const generationRecap =
        'Breakfast: yogurt and berries. Lunch: chicken and quinoa. Dinner: salmon. Snack: fruit. Daily total: 2000 calories, 150 g protein.';
    h.pending.single.complete(response(h.payloads.single,
        plan: toolPlan(), message: generationRecap));
    await tester.pumpAndSettle();
    expect(find.byType(MealPlanReview, skipOffstage: false), findsOneWidget);
    expect(find.text(generationRecap, skipOffstage: false), findsNothing);
    expect(find.text('Your meal plan is ready.', skipOffstage: false),
        findsOneWidget);
    expect(find.text('Your meal preview', skipOffstage: false), findsOneWidget);
    expect(
        find.byKey(const ValueKey('plan-target-macros'), skipOffstage: false),
        findsOneWidget);
    expect(find.byKey(const ValueKey('plan-total-macros'), skipOffstage: false),
        findsOneWidget);

    final before = h.coach.currentPlan!;
    h.coach.send('Move lunch to 1:30');
    await tester.pump();
    expect(h.coach.currentPlan, same(before));
    final updated = before.toJson(includeMealIds: true);
    (updated['meals'] as List)[1]['time'] = '13:30';
    const updateRecap =
        'Breakfast: yogurt and berries. Lunch: chicken and quinoa at 1:30. Dinner: salmon. Snack: fruit. Planned total: 2000 calories.';
    h.pending.last.complete(response(h.payloads.last,
        plan: updated, tool: 'set_meal_times', message: updateRecap));
    await tester.pumpAndSettle();
    expect(h.coach.currentPlan!.meals[1].time, '13:30');
    expect(h.coach.messages.where((m) => m.plan != null).length, 1);
    expect(find.byType(MealPlanReview, skipOffstage: false), findsOneWidget);
    expect(find.text(updateRecap, skipOffstage: false), findsNothing);
    expect(find.text('Updated your meal plan.', skipOffstage: false),
        findsOneWidget);
    expect(find.text('Save Meal Plan', skipOffstage: false), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'tool activity rotates once, survives rebuilds and ends on results',
      (tester) async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    Widget screen() => host(AiCoachScreen(controller: h.coach), disable: true);
    await tester.pumpWidget(screen());
    h.coach.send('Plan my meals tomorrow');
    expect(h.coach.selectPlanningMode(PlanningMode.free), isTrue);
    await tester.pump();
    final statusState = tester.state(find.byType(PlanningStatus));
    expect(find.text(PlanningStatus.messages.first), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(PlanningStatus.messages[1]), findsOneWidget);
    await tester.pumpWidget(screen());
    expect(tester.state(find.byType(PlanningStatus)), same(statusState));
    expect(find.text(PlanningStatus.messages[1]), findsOneWidget);
    expect(find.byType(PlanningStatus), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    expect(find.text(PlanningStatus.holdingMessage), findsOneWidget);
    h.pending.single.complete(response(h.payloads.single, plan: toolPlan()));
    await tester.pumpAndSettle();
    expect(find.byType(PlanningStatus), findsNothing);

    h.coach.send('What is fiber?');
    await tester.pumpAndSettle();
    expect(
        find.text(PlanningStatus.conversationMessages.first,
            skipOffstage: false),
        findsOneWidget);
    h.pending.last.complete(response(h.payloads.last,
        kind: 'conversation', message: 'Fiber supports digestion.'));
    await tester.pumpAndSettle();
    expect(find.text('Fiber supports digestion.'), findsOneWidget);
    expect(find.byType(PlanningStatus), findsNothing);

    h.coach.send('Move lunch');
    await tester.pumpAndSettle();
    expect(
        find.text(PlanningStatus.scheduleMessages.first, skipOffstage: false),
        findsOneWidget);
    h.pending.last.complete(response(h.payloads.last,
        kind: 'clarification', message: 'What time should lunch be?'));
    await tester.pumpAndSettle();
    expect(find.text('What time should lunch be?'), findsOneWidget);
    expect(find.byType(PlanningStatus), findsNothing);

    h.coach.send('I want fewer carbs');
    await tester.pumpAndSettle();
    expect(
        find.text(PlanningStatus.adjustmentMessages.first, skipOffstage: false),
        findsOneWidget);
    h.pending.last.completeError(const FormatException('invalid private data'));
    await tester.pumpAndSettle();
    expect(find.byType(PlanningStatus), findsNothing);
    expect(find.textContaining('invalid private data'), findsNothing);
    expect(find.textContaining('invalid action result'), findsOneWidget);
    h.coach.cancel();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cancelled tool turn removes activity and ignores late plan',
      (tester) async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    h.coach.send('Plan my meals tomorrow');
    expect(h.coach.selectPlanningMode(PlanningMode.free), isTrue);
    await tester.pump();
    expect(find.byType(PlanningStatus), findsOneWidget);
    h.coach.cancel();
    await tester.pump();
    expect(find.byType(PlanningStatus), findsNothing);
    h.pending.single.complete(response(h.payloads.single, plan: toolPlan()));
    await tester.pump(const Duration(seconds: 6));
    expect(h.coach.currentPlan, isNull);
    expect(find.byType(PlanningStatus), findsNothing);
    expect(find.textContaining('Stopped waiting'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'new plan waits for typed mode choice and resumes original request',
      (tester) async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    const original = 'Plan my meals tomorrow with extra protein';
    h.coach.send(original);
    await tester.pumpAndSettle();
    final requestId = h.coach.planningChoice!.requestId;
    expect(h.payloads, isEmpty);
    expect(h.coach.currentPlan, isNull);
    expect(find.text('Use Kitchen Only'), findsOneWidget);
    expect(find.text('Plan Freely'), findsOneWidget);
    await tester.tap(find.text('Plan Freely'));
    await tester.pump();
    expect(h.payloads.single['message'], original);
    expect(h.payloads.single['currentDate'], isNotNull);
    expect(h.payloads.single['planningMode'], 'free');
    expect(h.payloads.single.containsKey('offerPlanningChoice'), isFalse);
    expect(h.payloads.single['requestId'], requestId);
    expect(h.coach.selectPlanningMode(PlanningMode.free), isFalse);
    h.pending.last.complete(response(h.payloads.last, plan: toolPlan()));
    await tester.pumpAndSettle();
    expect(find.byType(MealPlanReview, skipOffstage: false), findsOneWidget);
    expect(h.coach.messages.where((m) => m.plan != null).length, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'empty Kitchen offers free fallback and cancel leaves plan intact',
      (tester) async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    h.coach.send('Plan my meals today');
    expect(h.coach.selectPlanningMode(PlanningMode.free), isTrue);
    await tester.pump();
    h.pending.single.complete(response(h.payloads.single, plan: toolPlan()));
    await tester.pump();
    final previous = h.coach.currentPlan;
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    h.coach.send('Make a new plan for Monday using my pantry');
    await tester.pumpAndSettle();
    expect(h.payloads.length, 1);
    await tester.tap(find.text('Use Kitchen Only'));
    await tester.pump();
    expect(h.payloads.last['planningMode'], 'kitchen');
    expect(h.coach.currentPlan, same(previous));
    h.pending.last.complete(response(h.payloads.last,
        kind: 'kitchenEmpty',
        message:
            'Your Kitchen is empty. Would you like me to plan freely instead?'));
    await tester.pumpAndSettle();
    expect(find.text('Plan Freely'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(
        find.widgetWithText(OutlinedButton, 'Use Kitchen Only'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(h.coach.currentPlan, same(previous));
    expect(h.payloads.length, 2);
    expect(find.text('Plan Freely'), findsNothing);
    expect(h.coach.selectPlanningMode(PlanningMode.free), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('stale planning choice cannot affect a newer conversation', () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    h.coach.send('Plan my meals today');
    await tick();
    expect(h.payloads, isEmpty);
    expect(h.coach.planningChoice, isNotNull);
    h.coach.send('What is fiber?');
    await tick();
    expect(h.coach.planningChoice, isNull);
    expect(h.coach.selectPlanningMode(PlanningMode.free), isFalse);
    h.pending.last.complete(response(h.payloads.last,
        kind: 'conversation', message: 'Fiber helps digestion.'));
    await tick();
    expect(h.coach.messages.last.text, 'Fiber helps digestion.');
  });

  test('empty Kitchen free fallback keeps original request and retry identity',
      () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    const original = 'Plan Monday meals with more protein';
    h.coach.send(original);
    await tick();
    expect(h.payloads, isEmpty);
    expect(h.coach.selectPlanningMode(PlanningMode.kitchen), isTrue);
    await tick();
    final requestId = h.payloads.last['requestId'];
    h.pending.last.complete(response(h.payloads.last,
        kind: 'kitchenEmpty',
        message: 'Your Kitchen is empty. Plan freely instead?'));
    await tick();
    expect(h.coach.selectPlanningMode(PlanningMode.free), isTrue);
    await tick();
    expect(h.payloads.last['message'], original);
    expect(h.payloads.last['requestId'], requestId);
    expect(h.payloads.last['planningMode'], 'free');
    final previous = h.coach.currentPlan;
    h.pending.last.completeError(const FormatException('temporary failure'));
    await tick();
    expect(h.coach.currentPlan, same(previous));
    h.coach.retry();
    await tick();
    expect(h.payloads.last['requestId'], requestId);
    expect(h.payloads.last['planningMode'], 'free');
    h.pending.last.complete(response(h.payloads.last, plan: toolPlan()));
    await tick();
    expect(h.coach.currentPlan, isNotNull);
    expect(h.coach.messages.where((m) => m.plan != null).length, 1);
  });

  test('failed replacement preserves existing cards after mode selection',
      () async {
    final h = ToolHarness();
    addTearDown(h.coach.dispose);
    await h.seed();
    final previous = h.coach.currentPlan;
    h.coach.send('Plan meals for next week');
    await tick();
    expect(h.payloads.length, 1);
    expect(h.coach.selectPlanningMode(PlanningMode.free), isTrue);
    await tick();
    h.pending.last.completeError(const FormatException('bad plan'));
    await tick();
    expect(h.coach.currentPlan, same(previous));
    expect(h.coach.messages.where((m) => m.plan != null).length, 1);
  });
}
