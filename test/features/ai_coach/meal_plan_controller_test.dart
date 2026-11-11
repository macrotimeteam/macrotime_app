import 'dart:async';
import 'dart:io';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'coach_test.dart' show FakeClient, tick;
import 'meal_preview_test.dart' show planFixture;

class FakeMealPlans implements MealPlanService {
  final requests = <({String message, String localId, DateTime date})>[];
  final pending = <Completer<MealPlanPreview>>[];
  final cancellations = <MealPlanCancellation?>[];
  final contexts = <MealPlanningContext?>[];
  @override
  Future<MealPlanPreview> generate(String message,
      {required String localId,
      required DateTime currentDate,
      MealPlanningContext? context,
      MealPlanCancellation? cancellation}) {
    cancellations.add(cancellation);
    contexts.add(context);
    requests.add((message: message, localId: localId, date: currentDate));
    final result = Completer<MealPlanPreview>();
    pending.add(result);
    return result.future;
  }

  void complete(int index) =>
      pending[index].complete(MealPlanPreview.fromJson(planFixture(),
          id: requests[index].localId,
          goals: contexts[index]?.goals ?? MealPlanningGoals.temporaryDefaults,
          temporaryGoals: contexts[index]?.temporaryGoals ?? true));
}

void main() {
  test(
      'structured route stays active until discard, then ordinary chat resumes',
      () async {
    final client = FakeClient();
    final plans = FakeMealPlans();
    final coach = CoachController(client, mealPlanService: plans);
    addTearDown(coach.dispose);
    expect(coach.send('make me a meal plan for tomorrow'), isTrue);
    expect(coach.busy, isTrue);
    expect(coach.status, 'Planning your meals...');
    expect(coach.send('duplicate'), isFalse);
    expect(client.prompts, isEmpty);
    plans.complete(0);
    await tick();
    expect(coach.busy, isFalse);
    expect(coach.messages.length, 2);
    expect(coach.messages.last.plan!.meals.length, 2);
    final id = coach.messages.last.plan!.id;
    coach.send('what is fiber?');
    await tick();
    expect(client.prompts, isEmpty);
    expect(coach.activePlanEditing, isTrue);
    coach.send('discard this plan');
    expect(coach.activePlanEditing, isFalse);
    coach.send('what is fiber?');
    await tick();
    expect(client.prompts, ['what is fiber?']);
    expect(
        client.histories.single.any(
            (message) => message.text == 'make me a meal plan for tomorrow'),
        isTrue);
    client.streams.single
        .add(const CoachEvent(CoachEventKind.delta, 'Fiber helps'));
    await tick();
    expect(coach.messages.last.text, 'Fiber helps');
    expect(coach.messages.last.plan, isNull);
    client.streams.single
        .add(const CoachEvent(CoachEventKind.answer, 'Fiber helps digestion.'));
    await tick();
    coach.send('plan my meals today');
    expect(plans.requests.last.localId, isNot(id));
    coach.cancel();
    plans.complete(1);
    await tick();
    expect(coach.messages.last.plan, isNull);
  });

  test(
      'ordinary nutrition questions still stream with a meal service installed',
      () async {
    final client = FakeClient();
    final plans = FakeMealPlans();
    final coach = CoachController(client, mealPlanService: plans);
    addTearDown(coach.dispose);
    coach.send('is salmon healthy?');
    await tick();
    client.streams.single
        .add(const CoachEvent(CoachEventKind.status, 'Preparing your answer…'));
    await tick();
    expect(coach.status, 'Preparing your answer…');
    client.streams.single.add(const CoachEvent(CoachEventKind.delta, 'Salmon'));
    await tick();
    expect(coach.messages.last.text, 'Salmon');
    client.streams.single.addError(const CoachFailure('Retry later'));
    await tick();
    coach.retry();
    await tick();
    client.streams.last.add(
        const CoachEvent(CoachEventKind.answer, 'Salmon contains protein.'));
    await tick();
    expect(coach.messages.length, 2);
    expect(coach.messages.last.state, CoachMessageState.complete);
    expect(plans.requests, isEmpty);
  });

  test('failed plan retries keep id, prompt, calendar anchor and user message',
      () async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(), mealPlanService: plans);
    addTearDown(coach.dispose);
    coach.send('plan my meals today');
    plans.pending.single.completeError(const CoachFailure('Please retry'));
    await tick();
    expect(coach.error, 'Please retry');
    expect(coach.messages.last.plan, isNull);
    expect(coach.send('new message'), isFalse);
    coach.retry();
    expect(plans.requests.last, plans.requests.first);
    plans.complete(1);
    await tick();
    expect(coach.error, isNull);
    expect(coach.messages.length, 2);
    expect(coach.messages.last.plan, isNotNull);
  });

  test('cancelled late results never replace a retried plan', () async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(), mealPlanService: plans);
    addTearDown(coach.dispose);
    coach.send('plan my meals today');
    coach.cancel();
    expect(coach.busy, isFalse);
    coach.retry();
    plans.complete(0);
    await tick();
    expect(coach.busy, isTrue);
    expect(coach.messages.last.plan, isNull);
    plans.complete(1);
    await tick();
    expect(coach.busy, isFalse);
    expect(coach.messages.last.plan, isNotNull);
  });

  test('dismissed failure allows chat without stale cards or failed history',
      () async {
    final plans = FakeMealPlans();
    final client = FakeClient();
    final coach = CoachController(client, mealPlanService: plans);
    addTearDown(coach.dispose);
    coach.send('plan my meals today');
    coach.cancel();
    coach.dismissFailure();
    expect(coach.send('what is fiber?'), isTrue);
    plans.complete(0);
    await tick();
    expect(coach.messages.last.plan, isNull);
    expect(coach.messages[0].state, CoachMessageState.complete);
    expect(coach.messages[1].state, CoachMessageState.failed);
    expect(client.histories.single, isEmpty);
    expect(client.prompts.single, 'what is fiber?');
  });

  test('timeout and disposal suppress late structured results', () async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(),
        mealPlanService: plans, planTimeout: const Duration(milliseconds: 5));
    coach.send('plan my meals today');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(coach.busy, isFalse);
    expect(coach.error, contains('took too long'));
    plans.complete(0);
    await tick();
    expect(coach.messages.last.plan, isNull);
    coach.retry();
    coach.dispose();
    plans.complete(1);
    await tick();
    expect(coach.messages.last.plan, isNull);
  });

  test(
      'production service authenticates then validates JSON with only its own request DTO',
      () async {
    var prepared = false;
    Map<String, Object?>? payload;
    final service = FirebaseMealPlanService(
        prepare: () async => prepared = true,
        transport: (data) async {
          expect(prepared, isTrue);
          payload = data;
          return planFixture();
        });
    final plan = await service.generate('plan my meals today',
        localId: 'stable', currentDate: DateTime(2026, 12, 31, 23, 59));
    expect(payload, {
      'schemaVersion': 1,
      'message': 'plan my meals today',
      'currentDate': '2026-12-31',
      'goals': MealPlanningGoals.temporaryDefaults.toJson()
    });
    expect(plan.meals.first.id, 'stable-0');
  });
  test('auth failure never calls structured transport', () async {
    final service = FirebaseMealPlanService(
        prepare: () async => throw const CoachFailure('Sign in'),
        transport: (_) async => fail('must not call transport'));
    await expectLater(
        service.generate('plan my meals today',
            localId: 'x', currentDate: DateTime(2026)),
        throwsA(isA<CoachFailure>()));
  });
  test(
      'malformed backend is an actionable failure with no fallback sample plan',
      () async {
    for (final raw in [
      null,
      'prose',
      {'schemaVersion': 1, 'meals': []}
    ]) {
      final service = FirebaseMealPlanService(
          prepare: () async {}, transport: (_) async => raw);
      await expectLater(
          service.generate('plan my meals today',
              localId: 'x', currentDate: DateTime(2026)),
          throwsA(isA<CoachFailure>().having(
              (e) => e.message, 'message', contains('invalid meal update'))));
    }
  });
  for (final code in [
    'not-found',
    'unauthenticated',
    'resource-exhausted',
    'deadline-exceeded',
    'unavailable'
  ]) {
    test('safe structured failure for $code', () async {
      final service = FirebaseMealPlanService(
          prepare: () async {},
          transport: (_) async => throw FirebaseFunctionsException(
              code: code, message: 'private provider payload'));
      await expectLater(
          service.generate('plan my meals today',
              localId: 'x', currentDate: DateTime(2026)),
          throwsA(isA<CoachFailure>().having((e) => e.message, 'safe message',
              isNot(contains('private provider')))));
    });
  }
  test(
      'future boundaries exist without production repository imports or destination writes',
      () {
    const context = MealPlanningContext(
        goals: MealPlanningGoals(
            calories: 2200, protein: 150, carbs: 220, fat: 70),
        preferences: ['rice'],
        allergies: ['peanut']);
    expect(context.goals.calories, 2200);
    for (final file in Directory('lib/features/ai_coach')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final source = file.readAsStringSync();
      expect(source, isNot(contains('package:macro_time/features/profile/')));
      expect(source, isNot(contains('package:macro_time/features/meal_log/')));
      expect(source, isNot(contains('package:macro_time/features/kitchen/')));
      expect(source, isNot(contains('implements ReviewedMealPlanDestination')));
    }
  });
}
