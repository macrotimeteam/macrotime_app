import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/coach_context.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/profile/models/nutrition_goal_assessment.dart';
import 'package:macro_time/features/profile/presentation/goal_setup_chat.dart';
import 'package:macro_time/features/profile/presentation/goal_setup_screen.dart';

class _FakeCoach implements CoachClient {
  final history = <List<CoachMessage>>[];

  @override
  Stream<CoachEvent> reply(
      String prompt, List<CoachMessage> messages, CoachContext context) async* {
    history.add(messages);
    expect(prompt, contains('How active is your typical day overall?'));
    yield const CoachEvent(CoachEventKind.answer,
        'Walking most days fits Lightly active.\nNEXT_CHOICE=lowActive');
  }
}

void main() {
  test('adult energy estimates check direction and unsafe weight-loss targets',
      () {
    const assessment = NutritionGoalAssessment(
      age: 35,
      equation: EnergyEquation.female,
      heightCm: 170,
      weightKg: 75,
      goal: WeightGoal.lose,
      targetKg: 40,
      workoutsPerWeek: 3,
      activity: DailyActivity.lowActive,
      metric: true,
    );
    expect(assessment.validationError, contains('underweight'));
    expect(assessment.calculate, throwsArgumentError);
  });

  testWidgets('recomposition skips target weight and saves a weight-based goal',
      (tester) async {
    final saved = <NutritionGoalAssessment>[];
    final losingWeight = NutritionGoalAssessment(
      age: 26,
      birthDate: DateTime(2000, 1, 8),
      equation: EnergyEquation.male,
      heightCm: 187.96,
      weightKg: 81.964,
      goal: WeightGoal.lose,
      targetKg: 79.7,
      workoutsPerWeek: 4,
      activity: DailyActivity.lowActive,
      metric: false,
    );
    expect(losingWeight.calculate().calories, 2830);
    await tester.pumpWidget(MaterialApp(
      home: GoalSetupScreen(
        initial: losingWeight,
        coach: _FakeCoach(),
        save: (assessment) async => saved.add(assessment),
      ),
    ));
    Future<void> continueSetup() async {
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }

    for (var i = 0; i < 4; i++) {
      await continueSetup();
    }
    final recompose = find.text('Lose fat and gain muscle');
    await tester.ensureVisible(recompose);
    await tester.tap(recompose);
    await tester.pumpAndSettle();
    await continueSetup();
    expect(find.text('How many days do you usually work out each week?'),
        findsOneWidget);
    await continueSetup();
    await continueSetup();
    expect(find.textContaining('Estimated maintenance for “Lightly active”'),
        findsOneWidget);
    expect(find.text('Target weight'), findsNothing);
    await tester.tap(find.text('Save goals'));
    await tester.pumpAndSettle();

    final restored = NutritionGoalAssessment.fromMap(saved.single.toMap());
    expect(restored.goal, WeightGoal.recompose);
    expect(restored.targetKg, restored.weightKg);
    expect(restored.calculate().protein, 131);
    expect(restored.calculate().calories,
        (restored.estimatedMaintenanceCalories / 10).round() * 10);
  });

  testWidgets('Change goals reveals the first prompt after navigation',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
              builder: (_) => GoalSetupScreen(
                coach: _FakeCoach(),
                save: (_) async {},
              ),
            )),
            child: const Text('Change goals'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change goals'));
    await tester.pump();

    final prompt = find.byWidgetPredicate((widget) =>
        widget is GoalChatBubble && widget.text == 'When were you born?');
    double opacity() => tester
        .widget<Opacity>(
            find.ancestor(of: prompt, matching: find.byType(Opacity)).first)
        .opacity;
    await tester.pump(const Duration(milliseconds: 125));
    final route = ModalRoute.of(tester.element(prompt));
    expect(route?.animation?.status, AnimationStatus.forward);
    expect(opacity(), 0);
    await tester
        .pump(route!.transitionDuration - const Duration(milliseconds: 124));
    expect(route.animation?.status, AnimationStatus.completed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(opacity(), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(opacity(), 1);
  });

  testWidgets(
      'Coach clarification supports follow-ups and requires accepting a suggestion',
      (tester) async {
    final coach = _FakeCoach();
    final accepted = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GoalSetupChat(
          client: coach,
          topic: 'How active is your typical day overall?',
          options: const {'lowActive': 'Lightly active'},
          onUseOption: accepted.add,
        ),
      ),
    ));
    Future<void> ask(String value) async {
      await tester.enterText(find.byType(TextField), value);
      await tester.tap(find.byTooltip('Send question'));
      await tester.pumpAndSettle();
    }

    await ask('I walk most days. Which option fits?');
    expect(find.text('Use Lightly active'), findsOneWidget);
    expect(accepted, isEmpty);
    await ask('Does it count if I walk for work?');
    expect(coach.history.last.map((message) => message.text), hasLength(2));
    await tester.tap(find.text('Use Lightly active'));
    expect(accepted, ['lowActive']);
  });
}
