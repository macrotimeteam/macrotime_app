import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/firebase_meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import 'package:macro_time/features/ai_coach/widgets/animated_coach_status.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show FakeClient, tick;
import 'meal_plan_adjustment_test.dart'
    show AdjustmentHarness, adjustmentFixture, replacementsFor;
import 'meal_schedule_test.dart' show timePatch;
import 'meal_planning_presentation_test.dart' show host;

class SuppliedContext implements MealPlanningContextProvider {
  SuppliedContext(this.value);
  FutureOr<MealPlanningContext> value;
  int calls = 0;
  @override
  FutureOr<MealPlanningContext> loadMealPlanningContext() {
    calls++;
    return value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  const defaults = MealPlanningGoals.temporaryDefaults;
  test(
      'temporary default provider has one set of non-personalized planning goals',
      () {
    final context =
        const DefaultMealPlanningContextProvider().loadMealPlanningContext();
    expect(context.goals.toJson(),
        {'calories': 2000.0, 'protein': 150.0, 'carbs': 200.0, 'fat': 67.0});
    expect(context.temporaryGoals, isTrue);
  });
  for (final (key, value) in [
    ('calories', -1.0),
    ('protein', double.infinity),
    ('carbs', double.nan),
    ('fat', 99999.0),
    ('protein', .5),
    ('calories', 0.0),
  ]) {
    test('invalid goal $key/$value is rejected', () {
      final raw = defaults.toJson()..[key] = value;
      expect(() => MealPlanningGoals.fromJson(raw), throwsFormatException);
    });
  }
  test('invalid injected goals fail before Firebase preparation or transport',
      () async {
    var prepares = 0, calls = 0;
    final service = FirebaseMealPlanService(prepare: () async {
      prepares++;
    }, transport: (_) async {
      calls++;
      return adjustmentFixture();
    });
    await expectLater(
        service.generate('Plan my meals today',
            localId: 'invalid',
            currentDate: DateTime(2026, 11, 10),
            context: const MealPlanningContext(
                goals: MealPlanningGoals(
                    calories: -1, protein: 150, carbs: 200, fat: 67))),
        throwsA(isA<CoachFailure>()
            .having((e) => e.retryable, 'retryable', isFalse)
            .having((e) => e.message, 'message', contains('goals'))));
    expect(prepares, 0);
    expect(calls, 0);
  });
  test(
      'default generation sends validated goals and ignores model-supplied aggregate totals',
      () async {
    Map<String, Object?>? sent;
    final raw = adjustmentFixture()..['totals'] = {'calories': 999999};
    final service = FirebaseMealPlanService(
        prepare: () async {},
        transport: (data) async {
          sent = data;
          return raw;
        });
    final plan = await service.generate('Plan my meals today',
        localId: 'goals', currentDate: DateTime(2026, 11, 10));
    expect(sent!['goals'], defaults.toJson());
    expect(plan.goals.toJson(), defaults.toJson());
    expect(plan.totals,
        {'calories': 1900.0, 'protein': 166.0, 'carbs': 176.0, 'fat': 60.0});
    expect(() => plan.totals['calories'] = 1, throwsUnsupportedError);
  });
  test('injected future context replaces defaults without a Profile dependency',
      () async {
    const goals =
        MealPlanningGoals(calories: 2400, protein: 180, carbs: 250, fat: 75);
    final provider = SuppliedContext(Future.value(
        const MealPlanningContext(goals: goals, temporaryGoals: false)));
    Map<String, Object?>? sent;
    final coach = CoachController(FakeClient(),
        planningContextProvider: provider,
        mealPlanService: FirebaseMealPlanService(
            prepare: () async {},
            transport: (data) async {
              sent = data;
              return adjustmentFixture();
            }));
    addTearDown(coach.dispose);
    coach.send('Plan my meals today');
    await tick();
    expect(provider.calls, 1);
    expect(sent!['goals'], goals.toJson());
    expect(coach.currentPlan!.goals.toJson(), goals.toJson());
    expect(coach.currentPlan!.temporaryGoals, isFalse);
  });
  testWidgets(
      'context is frozen once across generation retry and stale async preparation cannot dispatch',
      (tester) async {
    const goals =
        MealPlanningGoals(calories: 2400, protein: 180, carbs: 250, fat: 75);
    final provider = SuppliedContext(
        const MealPlanningContext(goals: goals, temporaryGoals: false));
    final calls = <Map<String, Object?>>[];
    final coach = CoachController(FakeClient(),
        planningContextProvider: provider,
        mealPlanService: FirebaseMealPlanService(
            prepare: () async {},
            transport: (data) async {
              calls.add(data);
              if (calls.length == 1) {
                throw const CoachFailure('Temporary', retryable: true);
              }
              return adjustmentFixture();
            }));
    addTearDown(coach.dispose);
    coach.send('Plan my meals today');
    await tester.pump();
    provider.value = const MealPlanningContext();
    await tester.pump(const Duration(milliseconds: 900));
    expect(provider.calls, 1);
    expect(calls.length, 2);
    expect(calls[1], calls[0]);
    expect(coach.currentPlan!.goals.toJson(), goals.toJson());
    final delayed = Completer<MealPlanningContext>();
    provider.value = delayed.future;
    coach.send('Plan my meals tomorrow');
    await tester.pump();
    coach.cancel();
    delayed.complete(const MealPlanningContext());
    await tester.pump();
    expect(calls.length, 2);
    expect(coach.currentPlan!.goals.toJson(), goals.toJson());
  });
  test(
      'recipe update changes only its macro contribution; time update changes no totals',
      () {
    final plan =
        MealPlanPreview.fromJson(adjustmentFixture(), id: 'macro-total');
    final replacement = replacementsFor(plan);
    replacement['replacements'][0]['meal']['nutrition'] = {
      'calories': 320,
      'protein': 25,
      'carbs': 30,
      'fat': 10
    };
    final updated = plan.applyReplacements(replacement,
        newId: 'replaced', targetIds: {plan.meals.last.id});
    expect(updated.goals, same(plan.goals));
    expect(updated.totals,
        {'calories': 1700.0, 'protein': 143.0, 'carbs': 164.0, 'fat': 52.0});
    for (var i = 0; i < 3; i++) {
      expect(updated.meals[i], same(plan.meals[i]));
    }
    final retimed = updated.applyTimeUpdates(
        timePatch(updated, {'dinner': '20:00'}),
        newId: 'retimed',
        targetIds: {updated.meals.last.id});
    expect(retimed.totals, updated.totals);
    expect(retimed.goals, same(updated.goals));
  });
  testWidgets(
      'repeated recipe/time updates keep exactly one plan and all user/normal chat messages',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tester.pump();
    final initialPlanMessageId = h.coach.currentPlanMessageId;
    h.coach.send('What is fiber?');
    await tester.pump();
    h.client.streams.single
        .add(const CoachEvent(CoachEventKind.answer, 'Fiber helps digestion.'));
    await tester.pump();
    final userMessages = ['Plan my meals tomorrow', 'What is fiber?'];
    for (var i = 0; i < 4; i++) {
      final old = h.coach.currentPlan!;
      final prompt =
          i == 0 ? "I don't like salmon" : 'Move dinner to ${i + 7} PM';
      userMessages.add(prompt);
      h.coach.send(prompt);
      await tester.pump();
      expect(
          h.coach.messages.where((m) => m.plan != null).single.plan, same(old));
      h.pending[i].complete(i == 0
          ? replacementsFor(old)
          : timePatch(old, {'dinner': '${i + 19}:00'}));
      await tester.pump();
      expect(h.coach.messages.where((m) => m.plan != null).single.plan,
          same(h.coach.currentPlan));
      expect(
          h.coach.messages.any((m) => m.id == initialPlanMessageId), isFalse);
      expect(
          h.coach.messages
              .where((m) => m.text == 'Fiber helps digestion.')
              .length,
          1);
      for (final text in userMessages) {
        expect(h.coach.messages.any((m) => m.text == text), isTrue);
      }
    }
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    await tester.pumpAndSettle();
    expect(find.byType(MealPlanReview, skipOffstage: false), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Save Meal Plan'), 250,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();
    expect(find.text('Adjust Plan'), findsOneWidget);
    expect(find.text('Save Meal Plan'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'class collision naturally retimes only dinner and supersedes the old cards',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tester.pump();
    final old = h.coach.currentPlan!;
    final totals = old.totals;
    h.coach.send('I have class at 6:30 pm');
    await tester.pump();
    expect(h.coach.scheduling, isTrue);
    expect(h.client.prompts, isEmpty);
    h.pending.single.complete(timePatch(old, {'dinner': '20:00'}));
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      expect(h.coach.currentPlan!.meals[i], same(old.meals[i]));
    }
    expect(h.coach.currentPlan!.meals.last.toJson(),
        {...old.meals.last.toJson(), 'time': '20:00'});
    expect(h.coach.currentPlan!.totals, totals);
    expect(h.coach.messages.where((m) => m.plan != null).length, 1);
    expect(h.coach.messages.any((m) => m.text == 'I have class at 6:30 pm'),
        isTrue);
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets(
        'compact target/planned summary fits a narrow phone at ${scale}x',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final plan = MealPlanPreview.fromJson(adjustmentFixture(), id: 'summary');
      await tester.pumpWidget(host(
          SingleChildScrollView(child: MealPlanReview(plan: plan)),
          disable: true));
      expect(find.text('Daily target · Temporary default'), findsOneWidget);
      expect(find.text('2,000 cal · 150P · 200C · 67F'), findsOneWidget);
      expect(find.text('1,900 cal · 166P · 176C · 60F'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
      'Thinking and Planning use identical animated text and white bubble presentation',
      (tester) async {
    TextStyle? baseline;
    BoxDecoration? bubble;
    final traces = <List<double>>[];
    for (final planning in [false, true]) {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      await tester.pumpWidget(host(AiCoachScreen(controller: h.coach)));
      h.coach.send(planning ? 'Plan my meals today' : 'What is fiber?');
      await tester.pump();
      final status = find.byType(AnimatedCoachStatus);
      expect(status, findsOneWidget);
      final text =
          find.descendant(of: status, matching: find.byType(Text)).first;
      final style = tester.widget<Text>(text).style;
      final container = tester.widget<Container>(
          find.ancestor(of: status, matching: find.byType(Container)).first);
      if (planning) {
        expect(style, baseline);
        expect(container.decoration, bubble);
      } else {
        baseline = style;
        bubble = container.decoration as BoxDecoration;
        expect(
            find.ancestor(
                of: find.text('Thinking…'),
                matching: find.byType(AnimatedCoachStatus)),
            findsOneWidget);
      }
      expect(bubble!.color, Colors.white);
      double opacity() => tester
          .widget<FadeTransition>(
              find.byKey(const ValueKey('planning-text-pulse')))
          .opacity
          .value;
      final values = [opacity()];
      await tester.pump(const Duration(milliseconds: 350));
      values.add(opacity());
      await tester.pump(const Duration(milliseconds: 350));
      values.add(opacity());
      traces.add(values);
      expect(values[0], closeTo(.65, .001));
      expect(values[1], inExclusiveRange(.65, 1));
      expect(values[2], closeTo(1, .001));
      await tester.pumpWidget(const SizedBox.shrink());
    }
    expect(traces[1], traces[0]);
  });
}
