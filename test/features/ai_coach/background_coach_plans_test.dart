import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/background_coach_plans.dart';
import 'package:macro_time/features/ai_coach/services/coach_meal_log.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/memory_meal_log_storage.dart';

import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show tick;
import 'coach_turn_test.dart' show ToolHarness, response, toolPlan;
import 'meal_planning_presentation_test.dart' show host;

class TestBackgroundPlans implements BackgroundCoachPlans {
  final jobs = StreamController<CoachPlanJob?>.broadcast();
  final requests = <Map<String, Object?>>[];
  final notifications = <String>[];
  final retired = <String>[];

  @override
  Stream<CoachPlanJob?> watch() => jobs.stream;

  @override
  Future<void> start(Map<String, Object?> request) async =>
      requests.add(request);

  @override
  Future<void> retire(String requestId) async {
    retired.add(requestId);
    jobs.add(null);
  }

  @override
  Future<CoachPlanNotification> registerNotification(String requestId,
      {required bool requestPermission}) async {
    if (requestPermission) notifications.add(requestId);
    return requestPermission
        ? CoachPlanNotification.enabled
        : CoachPlanNotification.permissionDenied;
  }

  CoachPlanJob job(Map<String, Object?> request, CoachPlanPhase phase,
          {Object? result}) =>
      CoachPlanJob(
          id: request['requestId'] as String,
          message: request['message'] as String,
          mode: request['planningMode'] as String? ?? 'turn',
          baseVersion: (request['current'] as Map?)?['versionId'] as String?,
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          phase: phase,
          result: result);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);

  testWidgets(
      'reset retires an accepted plan and clears the pending conversation',
      (tester) async {
    final h = ToolHarness();
    final plans = TestBackgroundPlans();
    final coach = CoachController(h.client,
        turnService: h.coach.turnService, backgroundPlans: plans);
    addTearDown(h.coach.dispose);
    addTearDown(coach.dispose);
    addTearDown(plans.jobs.close);

    await tester
        .pumpWidget(host(AiCoachScreen(controller: coach), disable: true));
    expect(coach.send('Plan my meals today'), isTrue);
    await tester.pump();
    await tester.tap(find.text('Plan Freely'));
    await tester.pump();
    final request = plans.requests.single;
    expect(coach.planAccepted, isTrue);
    expect(await coach.resetChat(), isTrue);
    await tester.pumpAndSettle();
    expect(coach.messages, isEmpty);
    expect(plans.retired, [request['requestId']]);
    plans.jobs.add(plans.job(request, CoachPlanPhase.queued));
    await tester.pump();
    expect(coach.messages, isEmpty);
    expect(coach.busy, isFalse);
  });

  testWidgets('Plan Freely keeps running when the user leaves Coach',
      (tester) async {
    final h = ToolHarness();
    final plans = TestBackgroundPlans();
    final coach = CoachController(h.client,
        turnService: h.coach.turnService, backgroundPlans: plans);
    addTearDown(h.coach.dispose);
    addTearDown(coach.dispose);
    addTearDown(plans.jobs.close);

    final planning = ValueNotifier(false);
    addTearDown(planning.dispose);
    Widget screen(bool active) => MealPlanningActivity(
        planning: planning,
        child: host(AiCoachScreen(controller: coach, active: active),
            disable: true));
    await tester.pumpWidget(screen(true));
    expect(coach.send('Plan my meals today'), isTrue);
    await tester.pump();
    await tester.tap(find.text('Plan Freely'));
    await tester.pump();
    expect(h.payloads, isEmpty);
    expect(planning.value, isTrue);
    final request = plans.requests.single;
    expect(request['planningMode'], 'free');
    await tester.pump();
    expect(find.textContaining('You can leave and come back'), findsOneWidget);
    expect(find.text('Stop response'), findsNothing);

    await tester.pumpWidget(screen(false));
    await tester.pump(const Duration(minutes: 3));
    expect(coach.busy, isTrue);
    expect(coach.error, isNull);
    expect(
        await coach.enablePlanNotifications(), CoachPlanNotification.enabled);
    expect(plans.notifications, [request['requestId']]);
    plans.jobs.add(plans.job(request, CoachPlanPhase.ready,
        result: response(request, plan: toolPlan())));
    await tester.pump();
    expect(coach.busy, isFalse);
    expect(planning.value, isFalse);
    expect(coach.currentPlan?.id, request['requestId']);
    await tester.pumpWidget(screen(true));
    await tester.pump();
    expect(find.text('Save Meal Plan'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('an appliance adjustment remains eligible for plan-ready notifications',
      () async {
    SharedPreferences.setMockInitialValues({});
    final h = ToolHarness();
    final plans = TestBackgroundPlans();
    final repository = MealLogRepository(MemoryMealLogStorage());
    final coach = CoachController(h.client,
        turnService: h.coach.turnService,
        backgroundPlans: plans,
        mealLog: CoachMealLog(open: () async => repository));
    addTearDown(h.coach.dispose);
    addTearDown(coach.dispose);
    addTearDown(plans.jobs.close);

    expect(coach.send('Plan my meals today'), isTrue);
    await tick();
    expect(h.payloads.single['localMeals'], isEmpty);
    h.pending.single.complete(response(h.payloads.single,
        kind: 'planningChoice',
        message: 'How would you like me to plan your meals?'));
    await tick();
    expect(coach.selectPlanningMode(PlanningMode.free), isTrue);
    await tick();
    expect(coach.error, isNull);
    final creation = plans.requests.single;
    plans.jobs.add(plans.job(creation, CoachPlanPhase.ready,
        result: response(creation, plan: toolPlan())));
    await tick();

    expect(coach.send('Air fry my lunch instead'), isTrue);
    await tick();
    final adjustment = plans.requests.last;
    expect(adjustment['backgroundTurn'], true);
    expect(coach.planAccepted, true);
    coach.cancel();
    expect(coach.busy, true);
    expect(
        await coach.enablePlanNotifications(), CoachPlanNotification.enabled);
    expect(plans.notifications, [adjustment['requestId']]);

    final updated = toolPlan();
    (updated['meals'] as List)[1]
        ['instructions'] = ['Air fry | Place in the basket.'];
    plans.jobs.add(plans.job(adjustment, CoachPlanPhase.ready,
        result: response(adjustment,
            plan: updated, tool: 'update_cooking_instructions')));
    await tick();
    expect(coach.currentPlan?.meals[1].instructions,
        ['Air fry | Place in the basket.']);
  });

  test('a yes after the day is already planned sends a request for tomorrow',
      () async {
    SharedPreferences.setMockInitialValues({});
    final h = ToolHarness();
    final repository = MealLogRepository(MemoryMealLogStorage());
    final coach = CoachController(h.client,
        turnService: h.coach.turnService,
        mealLog: CoachMealLog(open: () async => repository));
    addTearDown(h.coach.dispose);
    addTearDown(coach.dispose);
    expect(coach.send('Plan my meals for today'), isTrue);
    await tick();
    expect(coach.planningChoice, isNull);
    h.pending.single.complete(response(h.payloads.single,
        kind: 'conversation',
        message:
            'Your meals for today are already planned and fit your goals. Did you mean tomorrow?'));
    await tick();
    expect(coach.planningChoice, isNull);
    expect(coach.send('Yes, please'), isTrue);
    await tick();
    expect(h.payloads.last['message'], 'Plan my meals for tomorrow');
  });

  test('a fresh controller restores the pending job and its completed plan',
      () async {
    final h = ToolHarness();
    final plans = TestBackgroundPlans();
    final coach = CoachController(h.client,
        turnService: h.coach.turnService, backgroundPlans: plans);
    addTearDown(h.coach.dispose);
    addTearDown(coach.dispose);
    addTearDown(plans.jobs.close);
    final request = {
      'requestId': 'restore-plan',
      'message': 'Plan my meals today',
      'planningMode': 'free',
    };
    plans.jobs.add(plans.job(request, CoachPlanPhase.running));
    await tick();
    expect(coach.backgroundPlanning, isTrue);
    expect(coach.planAccepted, isTrue);
    expect(plans.requests, isEmpty);

    plans.jobs.add(plans.job(request, CoachPlanPhase.ready,
        result: response(request, plan: toolPlan())));
    await tick();
    final completed = coach.currentPlan;
    expect(completed?.id, 'restore-plan');
    plans.jobs.add(plans.job(request, CoachPlanPhase.ready,
        result: response(request, plan: toolPlan())));
    await tick();
    expect(coach.currentPlan, same(completed));
  });
}
