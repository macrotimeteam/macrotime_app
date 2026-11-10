import 'dart:async';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'coach_test.dart' show FakeClient;
import 'meal_plan_controller_test.dart' show FakeMealPlans;
import 'meal_preview_test.dart' show planFixture;

void main() {
  testWidgets(
      'two transient failures recover after 900/1800ms with one logical plan',
      (tester) async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(), mealPlanService: plans);
    addTearDown(coach.dispose);
    coach.send('Plan my meals for today');
    plans.pending[0]
        .completeError(const CoachFailure('Temporary', retryable: true));
    await tester.pump();
    expect(coach.error, isNull);
    expect(coach.planningRecovery, 1);
    await tester.pump(const Duration(milliseconds: 899));
    expect(plans.requests.length, 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(plans.requests.length, 2);
    plans.pending[1]
        .completeError(const CoachFailure('Temporary', retryable: true));
    await tester.pump();
    expect(coach.planningRecovery, 2);
    await tester.pump(const Duration(milliseconds: 1799));
    expect(plans.requests.length, 2);
    await tester.pump(const Duration(milliseconds: 1));
    plans.complete(2);
    await tester.pump();
    expect(plans.requests.length, 3);
    expect(plans.requests.every((request) => request == plans.requests.first),
        isTrue);
    expect(coach.messages.length, 2);
    expect(coach.messages.first.state, CoachMessageState.complete);
    expect(coach.messages.last.plan, isNotNull);
    expect(coach.planning, isFalse);
    await tester.pump(const Duration(minutes: 3));
    expect(plans.requests.length, 3);
  });
  testWidgets(
      'exhaustion fails honestly and manual retry gets a fresh bounded budget',
      (tester) async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(), mealPlanService: plans);
    addTearDown(coach.dispose);
    coach.send('plan my meals today');
    for (var attempt = 0; attempt < 3; attempt++) {
      plans.pending[attempt]
          .completeError(const CoachFailure('Temporary', retryable: true));
      await tester.pump();
      if (attempt < 2) {
        await tester.pump(Duration(milliseconds: attempt == 0 ? 900 : 1800));
      }
    }
    expect(coach.error, "Coach couldn't finish this meal plan. Please retry.");
    expect(coach.messages.last.state, CoachMessageState.failed);
    expect(coach.messages.last.plan, isNull);
    await tester.pump(const Duration(minutes: 3));
    expect(plans.requests.length, 3);
    coach.retry();
    expect(coach.planningRecovery, 0);
    for (var attempt = 3; attempt < 5; attempt++) {
      plans.pending[attempt]
          .completeError(const CoachFailure('Temporary', retryable: true));
      await tester.pump();
      await tester.pump(Duration(milliseconds: attempt == 3 ? 900 : 1800));
    }
    plans.complete(5);
    await tester.pump();
    expect(plans.requests.length, 6);
    expect(coach.messages.length, 2);
    expect(coach.messages.last.plan, isNotNull);
    expect(plans.requests.every((request) => request == plans.requests.first),
        isTrue);
  });
  testWidgets(
      'attempt timeout retries and stale earlier completion cannot replace success',
      (tester) async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(),
        mealPlanService: plans,
        planAttemptTimeout: const Duration(seconds: 2),
        planTimeout: const Duration(seconds: 10));
    addTearDown(coach.dispose);
    coach.send('plan my meals today');
    await tester.pump(const Duration(seconds: 2));
    expect(plans.cancellations[0]!.cancelled, isTrue);
    expect(coach.error, isNull);
    await tester.pump(const Duration(milliseconds: 900));
    plans.complete(1);
    await tester.pump();
    final accepted = coach.messages.last.plan;
    final stale = planFixture();
    stale['meals'][0]['name'] = 'Late stale meal';
    plans.pending[0].complete(
        MealPlanPreview.fromJson(stale, id: plans.requests.first.localId));
    await tester.pump();
    expect(coach.messages.last.plan, same(accepted));
    expect(
        coach.messages.last.plan!.meals.first.name, isNot('Late stale meal'));
    await tester.pump(const Duration(seconds: 20));
    expect(coach.error, isNull);
  });
  testWidgets(
      'overall budget terminates a stalled request and stops all retry work',
      (tester) async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(),
        mealPlanService: plans, planTimeout: const Duration(seconds: 1));
    addTearDown(coach.dispose);
    coach.send('plan my meals today');
    await tester.pump(const Duration(seconds: 1));
    expect(coach.planning, isFalse);
    expect(plans.cancellations.single!.cancelled, isTrue);
    await tester.pump(const Duration(minutes: 3));
    expect(plans.requests.length, 1);
    plans.complete(0);
    await tester.pump();
    expect(coach.messages.last.plan, isNull);
  });
  for (final cancelDuringDelay in [false, true]) {
    testWidgets(
        'cancellation stops ${cancelDuringDelay ? 'backoff' : 'in-flight'} work',
        (tester) async {
      final plans = FakeMealPlans();
      final coach = CoachController(FakeClient(), mealPlanService: plans);
      addTearDown(coach.dispose);
      coach.send('plan my meals today');
      if (cancelDuringDelay) {
        plans.pending.single
            .completeError(const CoachFailure('Temporary', retryable: true));
        await tester.pump();
      }
      coach.cancel();
      await tester.pump(const Duration(minutes: 3));
      expect(plans.requests.length, 1);
      expect(coach.messages.last.plan, isNull);
      if (!cancelDuringDelay) {
        expect(plans.cancellations.single!.cancelled, isTrue);
        plans.complete(0);
        await tester.pump();
        expect(coach.messages.last.plan, isNull);
      }
    });
  }
  testWidgets('disposal stops scheduled recovery without unhandled late errors',
      (tester) async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(), mealPlanService: plans);
    coach.send('plan my meals today');
    plans.pending.single
        .completeError(const CoachFailure('Temporary', retryable: true));
    await tester.pump();
    coach.dispose();
    await tester.pump(const Duration(minutes: 3));
    expect(plans.requests.length, 1);
  });
  for (final code in [
    'unauthenticated',
    'permission-denied',
    'invalid-argument',
    'not-found',
    'failed-precondition',
    'cancelled',
    'resource-exhausted'
  ]) {
    testWidgets('$code is not automatically retried', (tester) async {
      var calls = 0;
      final service = FirebaseMealPlanService(
          prepare: () async {},
          transport: (_) async {
            calls++;
            throw FirebaseFunctionsException(
                code: code, message: 'test failure');
          });
      final coach = CoachController(FakeClient(), mealPlanService: service);
      addTearDown(coach.dispose);
      coach.send('plan my meals today');
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(calls, 1);
      expect(coach.messages.last.state, CoachMessageState.failed);
    });
  }
  for (final code in [
    'unavailable',
    'deadline-exceeded',
    'internal',
    'network-request-failed'
  ]) {
    testWidgets('$code recovers automatically without changing the request',
        (tester) async {
      final calls = <Map<String, Object?>>[];
      final service = FirebaseMealPlanService(
          prepare: () async {},
          transport: (data) async {
            calls.add(data);
            if (calls.length == 1) {
              throw FirebaseFunctionsException(
                  code: code, message: 'test failure');
            }
            return planFixture();
          });
      final coach = CoachController(FakeClient(), mealPlanService: service);
      addTearDown(coach.dispose);
      coach.send('plan my meals today');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      expect(calls.length, 2);
      expect(calls.last, calls.first);
      expect(coach.messages.last.plan, isNotNull);
      expect(coach.error, isNull);
    });
  }
  testWidgets(
      'malformed structured data is regenerated without weakening validation',
      (tester) async {
    var calls = 0;
    final service = FirebaseMealPlanService(
        prepare: () async {},
        transport: (_) async {
          calls++;
          if (calls == 1) return {'schemaVersion': 1, 'meals': []};
          return planFixture();
        });
    final coach = CoachController(FakeClient(), mealPlanService: service);
    addTearDown(coach.dispose);
    coach.send('plan my meals today');
    await tester.pump();
    expect(coach.messages.last.plan, isNull);
    expect(coach.error, isNull);
    await tester.pump(const Duration(milliseconds: 900));
    expect(coach.messages.last.plan!.meals.length, 2);
  });
  test('cancellation during preparation prevents dispatching the callable',
      () async {
    final prepared = Completer<void>();
    var calls = 0;
    final token = MealPlanCancellation();
    final service = FirebaseMealPlanService(
        prepare: () => prepared.future,
        transport: (_) async {
          calls++;
          return planFixture();
        });
    final future = service.generate('plan my meals today',
        localId: 'x', currentDate: DateTime(2026), cancellation: token);
    final expectation = expectLater(
        future,
        throwsA(isA<CoachFailure>()
            .having((failure) => failure.retryable, 'retryable', isFalse)));
    token.cancel();
    prepared.complete();
    await expectation;
    expect(calls, 0);
  });
  testWidgets('normal chat has no meal retry loop', (tester) async {
    final client = FakeClient();
    final coach = CoachController(client, mealPlanService: FakeMealPlans());
    addTearDown(coach.dispose);
    coach.send('How much protein is in chicken breast?');
    await tester.pump();
    client.streams.single
        .addError(const CoachFailure('Temporary', retryable: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    expect(client.prompts.length, 1);
    expect(coach.planning, isFalse);
    expect(coach.error, 'Temporary');
  });
}
