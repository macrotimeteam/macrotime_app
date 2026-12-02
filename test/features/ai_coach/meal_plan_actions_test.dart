import 'dart:async';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import 'package:macro_time/features/ai_coach/widgets/planning_status.dart';
import '../../support/load_app_fonts.dart';
import 'meal_plan_adjustment_test.dart' show AdjustmentHarness, replacementsFor;
import 'meal_planning_presentation_test.dart' show host;

class RecordingDestination implements ReviewedMealPlanDestination {
  final received = <MealPlanPreview>[];
  Completer<void>? result;
  @override
  Future<void> saveReviewedPlan(MealPlanPreview plan) async {
    received.add(plan);
    await result?.future;
  }
}

Future<void> tapAction(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pump();
  await tester.tap(find.text(text));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  testWidgets('active plan shows chat helper and editing hint without a button',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tester.pump();
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    expect(find.text('Adjust Plan'), findsNothing);
    expect(find.text('Save Meal Plan'), findsOneWidget);
    expect(
        find.text('Adjust this plan anytime using the chat.'), findsOneWidget);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration!.hintText, "Tell Coach what you'd like to change");
    expect(h.coach.messages.length, 2);
    expect(h.pending, isEmpty);
    field.focusNode!.unfocus();
    await tester.pump();
    expect(
        tester.widget<TextField>(find.byType(TextField)).decoration!.hintText,
        "Tell Coach what you'd like to change");
    expect(h.coach.messages.length, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'active plan clarifies questions instead of returning normal chat advice',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tester.pump();
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    await tester.enterText(
        find.byType(TextField), 'How much protein is in salmon?');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    expect(h.client.prompts, isEmpty);
    expect(h.pending, isEmpty);
    expect(find.byType(PlanningStatus), findsNothing);
    expect(
        tester.widget<TextField>(find.byType(TextField)).decoration!.hintText,
        "Tell Coach what you'd like to change");
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'Save with no destination shows truthful future-integration message',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tester.pump();
    final plan = h.coach.currentPlan!;
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    await tapAction(tester, 'Save Meal Plan');
    expect(
        find.text(
            'Meal plan saving will be available when Meal Log is connected.'),
        findsOneWidget);
    expect(find.text('Saved'), findsNothing);
    expect(find.text('Added to Meal Log'), findsNothing);
    expect(h.coach.currentPlan, same(plan));
    expect(h.coach.activePlanEditing, isTrue);
    expect(h.pending, isEmpty);
    expect(h.coach.messages.length, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'only newest plan has actions and injected destination receives its exact model',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    final destination = RecordingDestination();
    final openedDates = <DateTime>[];
    h.seed();
    await tester.pump();
    final old = h.coach.currentPlan!;
    await tester.pumpWidget(host(
        AiCoachScreen(
            controller: h.coach,
            reviewedPlanDestination: destination,
            onPlanSaved: openedDates.add),
        disable: true));
    final oldState = tester.state(find.byType(MealPlanReview));
    h.coach.send("I don't like salmon");
    await tester.pump();
    h.pending.single.complete(replacementsFor(old));
    await tester.pumpAndSettle();
    final current = h.coach.currentPlan!;
    final reviews = tester
        .widgetList<MealPlanReview>(
            find.byType(MealPlanReview, skipOffstage: false))
        .toList();
    expect(reviews.length, 1);
    expect(reviews.where((r) => r.plan.id == old.id), isEmpty);
    expect(reviews.singleWhere((r) => r.plan.id == current.id).showActions,
        isTrue);
    expect(oldState.mounted, isFalse);
    expect(find.text('Adjust Plan'), findsNothing);
    expect(find.text('Save Meal Plan'), findsOneWidget);
    await tapAction(tester, 'Save Meal Plan');
    expect(destination.received.single, same(current));
    expect(openedDates.single, current.meals.first.date);
    expect(destination.received.single, isNot(same(old)));
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('saved plans open chat for an adjustment and save the revision',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    final destination = RecordingDestination();
    h.seed();
    await tester.pump();
    await tester.pumpWidget(host(
      AiCoachScreen(controller: h.coach, reviewedPlanDestination: destination),
      disable: true,
    ));

    await tapAction(tester, 'Save Meal Plan');
    await tester.pumpAndSettle();
    final original = destination.received.single;
    expect(find.text('Saved to Meal Log'), findsOneWidget);
    await tapAction(tester, 'Adjust Saved Plan');
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue);

    h.coach.send("I don't like salmon");
    await tester.pump();
    h.pending.single.complete(replacementsFor(original));
    await tester.pumpAndSettle();
    await tapAction(tester, 'Save Changes');
    await tester.pumpAndSettle();

    expect(destination.received, hasLength(2));
    expect(destination.received.last.id, isNot(original.id));
    expect(find.text('Saved to Meal Log'), findsOneWidget);
  });

  testWidgets(
      'injected save blocks double-dispatch and reports failure without saved claim',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    final destination = RecordingDestination()..result = Completer<void>();
    h.seed();
    await tester.pump();
    await tester.pumpWidget(host(
        AiCoachScreen(
            controller: h.coach, reviewedPlanDestination: destination),
        disable: true));
    await tapAction(tester, 'Save Meal Plan');
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Save Meal Plan'))
            .onPressed,
        isNull);
    expect(destination.received.length, 1);
    destination.result!.completeError(StateError('private sentinel'));
    await tester.pump();
    expect(find.text('The meal plan could not be saved. Please try again.'),
        findsOneWidget);
    expect(find.text('Saved'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets('actions wrap safely on narrow phone at ${scale}x text',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tester.pump();
      await tester.pumpWidget(host(
          SingleChildScrollView(
              child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: MealPlanReview(
                      plan: h.coach.currentPlan!,
                      showActions: true,
                      onSave: () {}))),
          disable: true));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save Meal Plan'));
      expect(find.text('Adjust Plan'), findsNothing);
      expect(find.text('Adjust this plan anytime using the chat.'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      if (scale == 2) {
        expect(
            tester
                .getTopLeft(
                    find.text('Adjust this plan anytime using the chat.'))
                .dy,
            greaterThan(tester.getTopLeft(find.text('Save Meal Plan')).dy));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
      'text pulses .65 to 1 and back over 1.4 seconds with no detached dots',
      (tester) async {
    await tester.pumpWidget(host(const PlanningStatus()));
    final pulse = find.byKey(const ValueKey('planning-text-pulse'));
    double value() => tester.widget<FadeTransition>(pulse).opacity.value;
    expect(find.text('•••'), findsNothing);
    expect(
        find.descendant(of: pulse, matching: find.text('Planning your meals…')),
        findsOneWidget);
    expect(value(), closeTo(.65, .001));
    await tester.pump(const Duration(milliseconds: 350));
    expect(value(), inExclusiveRange(.65, 1));
    await tester.pump(const Duration(milliseconds: 350));
    expect(value(), closeTo(1, .001));
    await tester.pump(const Duration(milliseconds: 700));
    expect(value(), closeTo(.65, .001));
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final accessible in [false, true]) {
    testWidgets(
        '${accessible ? 'accessible navigation' : 'disable animations'} stops pulse and transitions',
        (tester) async {
      await tester.pumpWidget(host(const PlanningStatus(),
          disable: !accessible, accessible: accessible));
      await tester.pump();
      final pulse = tester.widget<FadeTransition>(
          find.byKey(const ValueKey('planning-text-pulse')));
      expect(pulse.opacity.value, 1);
      expect(
          tester
              .widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher))
              .duration,
          Duration.zero);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(pulse.opacity.value, 1);
      expect(find.text(PlanningStatus.messages[1]), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
      'adjustment copy rotates every five seconds then holds neutral activity',
      (tester) async {
    await tester
        .pumpWidget(host(const PlanningStatus(adjusting: true), disable: true));
    expect(find.text(PlanningStatus.adjustmentMessages[0]), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 4999));
    expect(find.text(PlanningStatus.adjustmentMessages[1]), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(find.text(PlanningStatus.adjustmentMessages[1]), findsOneWidget);
    for (var i = 2; i < PlanningStatus.adjustmentMessages.length; i++) {
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text(PlanningStatus.adjustmentMessages[i]), findsOneWidget);
    }
    await tester.pump(const Duration(seconds: 30));
    expect(find.text(PlanningStatus.holdingMessage), findsOneWidget);
    expect(find.text('•••'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final outcome in ['success', 'failure', 'cancel']) {
    testWidgets(
        'adjustment $outcome removes status/timers and preserves atomic current plan',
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
      await tester.pump();
      // The current plan summary may require another lazy-list measurement.
      await tester.pump();
      await tester.pump();
      expect(find.text('Updating your meal plan…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('Finding a replacement…'), findsOneWidget);
      if (outcome == 'success') {
        h.pending.single.complete(replacementsFor(old));
      } else if (outcome == 'failure') {
        h.pending.single.completeError(FirebaseFunctionsException(
            code: 'invalid-argument', message: 'private'));
      } else {
        h.coach.cancel();
        h.pending.single.complete(replacementsFor(old));
      }
      await tester.pumpAndSettle();
      expect(find.byType(PlanningStatus), findsNothing);
      expect(h.coach.currentPlan,
          outcome == 'success' ? isNot(same(old)) : same(old));
      await tester.pump(const Duration(minutes: 3));
      expect(h.pending.length, 1);
      expect(find.byType(PlanningStatus), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
