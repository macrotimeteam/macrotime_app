import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/firebase_meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/meal_planning_intent.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show FakeClient;
import 'meal_plan_adjustment_test.dart' show adjustmentFixture, replacementsFor;
import 'meal_plan_controller_test.dart' show FakeMealPlans;
import 'meal_planning_presentation_test.dart' show host;
import 'meal_schedule_test.dart' show timePatch;
import 'working_meal_plan_test.dart' show SuppliedContext;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);

  testWidgets(
      'review displays active injected goals and actual validated totals',
      (tester) async {
    const goals =
        MealPlanningGoals(calories: 2400, protein: 180, carbs: 250, fat: 75);
    final provider = SuppliedContext(
        const MealPlanningContext(goals: goals, temporaryGoals: false));
    Map<String, Object?>? sent;
    final coach = CoachController(FakeClient(),
        planningContextProvider: provider,
        mealPlanService: FirebaseMealPlanService(
            prepare: () async {},
            transport: (data) async {
              sent = data;
              return adjustmentFixture()..['totals'] = {'calories': 2400};
            }));
    addTearDown(coach.dispose);
    coach.send('Plan my meals today');
    await tester.pump();
    await tester.pumpWidget(host(
        SingleChildScrollView(child: MealPlanReview(plan: coach.currentPlan!)),
        disable: true));
    expect(sent!['goals'], goals.toJson());
    expect(find.text('Daily target'), findsOneWidget);
    expect(find.text('2,400 cal · 180P · 250C · 75F'), findsOneWidget);
    expect(find.text('1,900 cal · 166P · 176C · 60F'), findsOneWidget);
    expect(find.textContaining('Temporary default'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('displayed actual totals change only with recipe contributions',
      (tester) async {
    final original =
        MealPlanPreview.fromJson(adjustmentFixture(), id: 'initial');
    Future<void> show(MealPlanPreview plan) => tester.pumpWidget(host(
        SingleChildScrollView(child: MealPlanReview(plan: plan)),
        disable: true));
    await show(original);
    expect(find.text('2,000 cal · 150P · 200C · 67F'), findsOneWidget);
    expect(find.text('1,900 cal · 166P · 176C · 60F'), findsOneWidget);
    final patch = replacementsFor(original);
    patch['replacements'][0]['meal']['nutrition'] = {
      'calories': 320,
      'protein': 25,
      'carbs': 30,
      'fat': 10
    };
    final replaced = original.applyReplacements(patch,
        newId: 'replaced', targetIds: {original.meals.last.id});
    await show(replaced);
    expect(find.text('1,700 cal · 143P · 164C · 52F'), findsOneWidget);
    expect(find.text('1,900 cal · 166P · 176C · 60F'), findsNothing);
    for (var i = 0; i < 3; i++) {
      expect(replaced.meals[i], same(original.meals[i]));
    }
    final retimed = replaced.applyTimeUpdates(
        timePatch(replaced, {'dinner': '20:00'}),
        newId: 'retimed',
        targetIds: {replaced.meals.last.id});
    await show(retimed);
    expect(retimed.totals, replaced.totals);
    expect(find.text('1,700 cal · 143P · 164C · 52F'), findsOneWidget);
    expect(find.text('2,000 cal · 150P · 200C · 67F'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('macro quality exhaustion does not restart automatic generation',
      (tester) async {
    var calls = 0;
    final coach = CoachController(FakeClient(),
        mealPlanService: FirebaseMealPlanService(
            prepare: () async {},
            transport: (_) async {
              calls++;
              if (calls == 1) return adjustmentFixture();
              throw FirebaseFunctionsException(
                  code: 'failed-precondition',
                  message: 'private provider text',
                  details: const {'reason': 'macro-targets-not-met'});
            }));
    addTearDown(coach.dispose);
    coach.send('Plan my meals today');
    await tester.pump();
    final old = coach.currentPlan;
    coach.send('Plan my meals tomorrow');
    await tester.pump();
    expect(coach.error, contains('close enough to your goals'));
    expect(coach.error, isNot(contains('private provider')));
    expect(coach.currentPlan, same(old));
    await tester.pump(const Duration(minutes: 3));
    expect(calls, 2);
    expect(coach.messages.where((m) => m.plan != null).length, 1);
  });

  for (final prompt in [
    'Use Kitchen Only',
    'Plan my meals tomorrow using only my kitchen',
    'Plan my meals today, use Kitchen-only',
    'Give me lunch using only my kitchen',
  ]) {
    testWidgets(
        'empty Kitchen requires explicit free-planning consent: $prompt',
        (tester) async {
      final plans = FakeMealPlans(), client = FakeClient();
      final coach = CoachController(client, mealPlanService: plans);
      addTearDown(coach.dispose);
      coach.send(prompt);
      await tester.pump();
      expect(plans.requests, isEmpty);
      expect(client.prompts, isEmpty);
      expect(
          coach.messages.last.text, contains('Would you like to Plan Freely?'));
      expect(coach.currentPlan, isNull);
      coach.send('Plan Freely');
      await tester.pump();
      expect(plans.requests.length, 1);
      expect(isKitchenOnlyMealRequest(plans.requests.single.message), isFalse);
      expect(plans.requests.single.message, contains('Plan freely.'));
      if (prompt.contains('tomorrow')) {
        expect(plans.requests.single.message, contains('tomorrow'));
      }
      if (prompt.contains('lunch')) {
        expect(plans.requests.single.message, contains('lunch'));
        expect(plans.requests.single.message,
            isNot(contains('Plan my meals today')));
      }
      expect(coach.messages.where((m) => m.text == prompt).length, 1);
      expect(coach.messages.where((m) => m.text == 'Plan Freely').length, 1);
      plans.complete(0);
      await tester.pump();
      expect(coach.currentPlan, isNotNull);
    });
  }
  testWidgets(
      'ordinary Kitchen questions remain chat and do not generate plans',
      (tester) async {
    final plans = FakeMealPlans(), client = FakeClient();
    final coach = CoachController(client, mealPlanService: plans);
    addTearDown(coach.dispose);
    coach.send('Why use Kitchen Only?');
    await tester.pump();
    expect(plans.requests, isEmpty);
    expect(client.prompts, ['Why use Kitchen Only?']);
    coach.cancel();
    await tester.pump();
  });
  test('entire-day example routes into structured generation', () {
    expect(isMealPlanningRequest('Give me meals for the entire day'), isTrue);
  });
}
