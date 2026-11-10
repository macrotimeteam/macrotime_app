import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/widgets/animated_coach_status.dart';
import 'package:macro_time/features/ai_coach/widgets/planning_status.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show FakeClient;
import 'meal_planning_presentation_test.dart' show host;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  testWidgets(
      'normal Thinking pulses and real status changes cross-fade without plan rotation',
      (tester) async {
    final client = FakeClient();
    final controller = CoachController(client);
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: controller)));
    controller.send('What is fiber?');
    await tester.pump();
    expect(find.byType(AnimatedCoachStatus), findsOneWidget);
    expect(find.byType(PlanningStatus), findsNothing);
    final pulse = find.byKey(const ValueKey('planning-text-pulse'));
    double opacity() => tester.widget<FadeTransition>(pulse).opacity.value;
    expect(opacity(), closeTo(.65, .001));
    await tester.pump(const Duration(milliseconds: 350));
    expect(opacity(), inExclusiveRange(.65, 1));
    await tester.pump(const Duration(milliseconds: 350));
    expect(opacity(), closeTo(1, .001));
    await tester.pump(const Duration(milliseconds: 700));
    expect(opacity(), closeTo(.65, .001));
    client.streams.single
        .add(const CoachEvent(CoachEventKind.status, 'Preparing your answer…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(find.text('Thinking…'), findsOneWidget);
    expect(find.text('Preparing your answer…'), findsOneWidget);
    expect(
        tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher)).duration,
        const Duration(milliseconds: 220));
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('Thinking…'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Preparing your answer…'), findsOneWidget);
    expect(find.text('•••'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    client.streams.single.add(
        const CoachEvent(CoachEventKind.answer, 'Fiber supports digestion.'));
    await tester.pumpAndSettle();
    expect(find.byType(AnimatedCoachStatus), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final accessible in [false, true]) {
    testWidgets(
        'normal chat respects ${accessible ? 'accessible navigation' : 'disable animations'}',
        (tester) async {
      final controller = CoachController(FakeClient());
      addTearDown(controller.dispose);
      await tester.pumpWidget(host(AiCoachScreen(controller: controller),
          disable: !accessible, accessible: accessible));
      controller.send('What is fiber?');
      await tester.pump();
      await tester.pump();
      expect(
          tester
              .widget<FadeTransition>(
                  find.byKey(const ValueKey('planning-text-pulse')))
              .opacity
              .value,
          1);
      expect(
          tester
              .widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher))
              .duration,
          Duration.zero);
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('Thinking…'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final cancel in [false, true]) {
    testWidgets('normal status unmounts on ${cancel ? 'cancel' : 'failure'}',
        (tester) async {
      final client = FakeClient();
      final coach = CoachController(client);
      addTearDown(coach.dispose);
      await tester.pumpWidget(host(AiCoachScreen(controller: coach)));
      coach.send('What is fiber?');
      await tester.pump();
      if (cancel) {
        coach.cancel();
      } else {
        client.streams.single.addError(const CoachFailure('Could not answer'));
      }
      await tester.pumpAndSettle();
      expect(find.byType(AnimatedCoachStatus), findsNothing);
      await tester.pump(const Duration(minutes: 1));
      expect(find.byType(AnimatedCoachStatus), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
