import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/coach_context.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/profile/models/nutrition_goal_assessment.dart';
import 'package:macro_time/features/profile/presentation/goal_setup_chat.dart';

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
