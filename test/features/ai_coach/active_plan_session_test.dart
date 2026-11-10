import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/meal_plan_adjustment_kind.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/firebase_meal_plan_adjustment_service.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_failures.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import 'package:macro_time/features/ai_coach/widgets/coach_response_text.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show FakeClient, tick;
import 'meal_plan_adjustment_test.dart'
    show AdjustmentHarness, adjustmentFixture, replacementsFor;
import 'meal_schedule_test.dart' show timePatch;
import 'meal_planning_presentation_test.dart' show host;
import 'working_meal_plan_test.dart' show SuppliedContext;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  for (final text in [
    'I have class at 6:30',
    'I workout from 7 to 8 and get home at 8:30',
    'Move lunch to 1',
    'Make it later',
    'What should I eat before a workout?',
    'What is fiber?',
    'I forgot lunch'
  ]) {
    test(
        'active session interprets or clarifies context without coachChat: $text',
        () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      expect(h.coach.activePlanEditing, isFalse);
      h.seed();
      await tick();
      final old = h.coach.currentPlan;
      expect(h.coach.activePlanEditing, isTrue);
      h.coach.send(text);
      await tick();
      expect(h.client.prompts, isEmpty);
      expect(h.coach.currentPlan, same(old));
      expect(h.coach.messages.last.text, isNotEmpty);
      expect(h.pending, isEmpty);
      if (text.contains('class') ||
          text.contains('workout') ||
          text.contains('later') ||
          text.contains('Move lunch')) {
        expect(
            h.coach.pendingAdjustment!.kind, MealPlanAdjustmentKind.schedule);
      }
    });
  }
  for (final text in [
    "I don't like salmon",
    "I don't like fish",
    'Make dinner vegetarian',
    'More protein at breakfast'
  ]) {
    test(
        'active recipe edit routes automatically and replaces only its targets: $text',
        () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tick();
      final old = h.coach.currentPlan!;
      h.coach.send(text);
      await tick();
      expect(h.coach.adjusting, isTrue);
      expect(h.client.prompts, isEmpty);
      final ids = {
        text.contains('breakfast') ? old.meals.first.id : old.meals.last.id
      };
      final result = replacementsFor(old, targets: ids);
      h.pending.single.complete(text.contains('fish')
          ? {...result, 'targetMealIds': ids.toList()}
          : result);
      await tick();
      final current = h.coach.currentPlan!;
      for (var i = 0; i < old.meals.length; i++) {
        if (!ids.contains(old.meals[i].id)) {
          expect(current.meals[i], same(old.meals[i]));
        }
      }
      expect(
          h.coach.messages.where((message) => message.plan != null).single.plan,
          same(current));
    });
  }
  test(
      'multi-meal recipe edit stays an edit instead of generating a whole new day',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tick();
    final old = h.coach.currentPlan!;
    h.coach.send('Make breakfast savory and dinner vegetarian');
    await tick();
    expect(h.coach.adjusting, isTrue);
    expect(h.plans.requests.length, 1);
    h.pending.single.complete(
        replacementsFor(old, targets: {old.meals.first.id, old.meals.last.id}));
    await tick();
    expect(h.coach.currentPlan!.meals[1], same(old.meals[1]));
    expect(h.coach.currentPlan!.meals[2], same(old.meals[2]));
  });
  for (final text in [
    'discard this plan',
    'cancel this plan',
    'discard plan'
  ]) {
    test('$text ends editing, removes cards and permits normal chat', () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tick();
      h.coach.send(text);
      expect(h.coach.activePlanEditing, isFalse);
      expect(h.coach.currentPlan, isNull);
      expect(
          h.coach.messages.where((message) => message.plan != null), isEmpty);
      h.coach.send('What is fiber?');
      await tick();
      expect(h.client.prompts, ['What is fiber?']);
      h.client.streams.single.add(
          const CoachEvent(CoachEventKind.answer, 'Fiber supports digestion.'));
      await tick();
    });
  }
  for (final text in ['start over', 'make me a new meal plan']) {
    test('$text starts a new flow and retains the old plan until success',
        () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tick();
      final old = h.coach.currentPlan!;
      h.coach.send(text);
      expect(h.plans.requests.length, 2);
      expect(h.coach.currentPlan, same(old));
      expect(h.client.prompts, isEmpty);
      h.plans.complete(1);
      await tick();
      expect(h.coach.currentPlan, isNot(same(old)));
      expect(
          h.coach.messages.where((message) => message.plan != null).length, 1);
    });
  }
  test('vague later request clarifies the meal and preserves timing intent',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tick();
    final old = h.coach.currentPlan!;
    h.coach.send('Make it later');
    expect(h.coach.messages.last.text,
        'Which meal would you like me to move later?');
    h.coach.send('dinner');
    await tick();
    expect(h.payloads.single['message'], 'Make it later');
    expect(h.payloads.single['clarification'], 'dinner');
    h.pending.single.complete(timePatch(old, {'dinner': '20:00'}));
    await tick();
    expect(h.coach.currentPlan!.totals, old.totals);
  });
  testWidgets(
      'gym/come-home context produces one structured time-only response',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    final raw = adjustmentFixture();
    raw['meals'][2]['time'] = '16:00';
    raw['meals'][3]['time'] = '19:00';
    h.seed(fixture: raw);
    await tester.pump();
    final old = h.coach.currentPlan!;
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    h.coach.send('I go to the gym from 7 pm to 8 pm and come home at 8:30');
    await tester.pump();
    expect(h.coach.scheduling, isTrue);
    expect(h.client.prompts, isEmpty);
    h.pending.single
        .complete(timePatch(old, {'snack': '17:30', 'dinner': '20:30'}));
    await tester.pumpAndSettle();
    final plan = h.coach.currentPlan!;
    expect(plan.meals[0], same(old.meals[0]));
    expect(plan.meals[1], same(old.meals[1]));
    for (var i = 2; i < 4; i++) {
      expect(plan.meals[i].toJson(),
          {...old.meals[i].toJson(), 'time': i == 2 ? '17:30' : '20:30'});
    }
    expect(plan.totals, old.totals);
    expect(find.byType(CoachResponseText), findsNothing);
    expect(find.byType(MealPlanReview, skipOffstage: false), findsOneWidget);
    expect(find.text('Adjust Plan'), findsNothing);
    expect(
        find.text('Adjust this plan anytime using the chat.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  final failures = [
    ('deadline-exceeded', null, CoachFailureReason.timeout),
    ('internal', 'unreadable-response', CoachFailureReason.invalidStructure),
    ('internal', 'semantic-target-invalid', CoachFailureReason.semanticTarget),
    (
      'failed-precondition',
      'macro-targets-not-met',
      CoachFailureReason.macroTargets
    ),
    (
      'invalid-argument',
      'schedule-parse-failed',
      CoachFailureReason.scheduleParsing
    ),
    ('unauthenticated', null, CoachFailureReason.authentication),
    ('unavailable', null, CoachFailureReason.connection),
    (
      'failed-precondition',
      'category-exclusion-not-met',
      CoachFailureReason.categoryExclusion
    ),
  ];
  for (final (code, reason, expected) in failures) {
    test('safe error mapping: $expected', () async {
      final plan = MealPlanPreview.fromJson(adjustmentFixture(), id: 'reason');
      final service = FirebaseMealPlanAdjustmentService(
          prepare: () async {},
          transport: (_) async {
            throw FirebaseFunctionsException(
                code: code,
                message: 'PRIVATE raw stack HTTP 503 system prompt',
                details: {'reason': reason, 'private': 'PRIVATE'});
          });
      await expectLater(
          service.adjust(plan, 'Make dinner vegetarian', localId: 'retry'),
          throwsA(isA<CoachFailure>()
              .having((failure) => failure.reason, 'reason', expected)
              .having((failure) => failure.message, 'message',
                  mealPlanFailure(expected).message)
              .having((failure) => failure.message, 'safe',
                  isNot(contains('PRIVATE')))));
    });
  }
  testWidgets(
      'exhaustion shows the cause; retry keeps plan, goals and one user message',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tester.pump();
    final old = h.coach.currentPlan!;
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    h.coach.send('Make dinner vegetarian');
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      h.pending[i].completeError(FirebaseFunctionsException(
          code: 'unavailable', message: 'PRIVATE Firebase HTTP 503'));
      await tester.pump();
      if (i < 2) await tester.pump(Duration(milliseconds: i == 0 ? 900 : 1800));
    }
    await tester.pumpAndSettle();
    expect(h.coach.errorReason, CoachFailureReason.connection);
    expect(find.text(mealPlanFailure(CoachFailureReason.connection).message),
        findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.textContaining('PRIVATE'), findsNothing);
    expect(h.coach.currentPlan, same(old));
    h.coach.retry();
    await tester.pump();
    expect(h.payloads.last, h.payloads.first);
    h.pending.last.complete(replacementsFor(old));
    await tester.pumpAndSettle();
    expect(h.coach.currentPlan!.goals, same(old.goals));
    expect(
        h.coach.messages
            .where((message) => message.text == 'Make dinner vegetarian')
            .length,
        1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'macro-quality manual retry freezes injected goals and never duplicates the request',
      (tester) async {
    const goals =
        MealPlanningGoals(calories: 2400, protein: 180, carbs: 250, fat: 75);
    final context = SuppliedContext(
        const MealPlanningContext(goals: goals, temporaryGoals: false));
    final payloads = <Map<String, Object?>>[];
    final coach = CoachController(FakeClient(),
        planningContextProvider: context,
        mealPlanService: FirebaseMealPlanService(
            prepare: () async {},
            transport: (data) async {
              payloads.add(data);
              if (payloads.length == 1) {
                throw FirebaseFunctionsException(
                    code: 'failed-precondition',
                    message: 'PRIVATE provider text',
                    details: const {'reason': 'macro-targets-not-met'});
              }
              return adjustmentFixture();
            }));
    addTearDown(coach.dispose);
    coach.send('Plan my meals today');
    await tester.pump();
    expect(coach.errorReason, CoachFailureReason.macroTargets);
    expect(coach.error, contains('98–102%'));
    context.value = const MealPlanningContext();
    coach.retry();
    await tester.pump();
    expect(payloads[1], payloads[0]);
    expect(context.calls, 1);
    expect(coach.currentPlan!.goals.toJson(), goals.toJson());
    expect(
        coach.messages
            .where((message) => message.text == 'Plan my meals today')
            .length,
        1);
  });
}
