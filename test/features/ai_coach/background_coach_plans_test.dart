import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/background_coach_plans.dart';

import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show tick;
import 'coach_turn_test.dart' show ToolHarness, response, toolPlan;
import 'meal_planning_presentation_test.dart' show host;

class TestBackgroundPlans implements BackgroundCoachPlans {
  final jobs = StreamController<CoachPlanJob?>.broadcast();
  final requests = <Map<String, Object?>>[];
  final notifications = <String>[];

  @override
  Stream<CoachPlanJob?> watch() => jobs.stream;

  @override
  Future<void> start(Map<String, Object?> request) async =>
      requests.add(request);

  @override
  Future<void> retire(String requestId) async {}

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
          mode: request['planningMode'] as String,
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          phase: phase,
          result: result);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);

  testWidgets('Plan Freely keeps running when the user leaves Coach',
      (tester) async {
    final h = ToolHarness();
    final plans = TestBackgroundPlans();
    final coach = CoachController(h.client,
        turnService: h.coach.turnService, backgroundPlans: plans);
    addTearDown(h.coach.dispose);
    addTearDown(coach.dispose);
    addTearDown(plans.jobs.close);

    Widget screen(bool active) =>
        host(AiCoachScreen(controller: coach, active: active), disable: true);
    await tester.pumpWidget(screen(true));
    expect(coach.send('Plan my meals today'), isTrue);
    await tester.pump();
    await tester.tap(find.text('Plan Freely'));
    await tester.pump();
    expect(h.payloads, isEmpty);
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
    expect(coach.currentPlan?.id, request['requestId']);
    await tester.pumpWidget(screen(true));
    await tester.pump();
    expect(find.text('Save Meal Plan'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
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
