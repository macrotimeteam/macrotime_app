import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/ai_coach/data/coach_chat_repository.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/background_coach_plans.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/meal_log/repositories/memory_meal_log_storage.dart';

import '../../support/load_app_fonts.dart';
import 'background_coach_plans_test.dart' show TestBackgroundPlans;
import 'coach_test.dart' show FakeClient, tick;
import 'coach_turn_test.dart' show ToolHarness, response, toolPlan;

void main() {
  setUpAll(loadAppFonts);

  testWidgets(
      'New chat archives the conversation and History can reopen and delete it',
      (tester) async {
    final disk = MemoryMealLogStorage();
    final repository = CoachChatRepository(open: () async => disk);
    final client = FakeClient();
    final coach = CoachController(client, chatRepository: repository);
    addTearDown(coach.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: AiCoachScreen(controller: coach)),
    ));
    await tester.pumpAndSettle();

    Future<void> choose(String action) async {
      await tester.tap(find.byTooltip('Chat options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    expect(coach.send('Lunch ideas?'), isTrue);
    await tester.pump();
    client.streams.single
        .add(const CoachEvent(CoachEventKind.answer, 'Try lentil soup.'));
    await tester.pumpAndSettle();
    unawaited(client.streams.single.close());
    await choose('New chat');
    expect(coach.messages, isEmpty);
    expect((await repository.load()).activeId, isNull);

    await choose('Chat history');
    await tester.tap(find.text('Lunch ideas?'));
    await tester.pumpAndSettle();
    expect(find.text('Try lentil soup.'), findsOneWidget);
    expect(coach.messages.last.text, 'Try lentil soup.');

    await choose('Chat history');
    await tester.tap(find.byTooltip('Delete chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete chat'));
    await tester.pumpAndSettle();
    expect(find.text('No past chats yet.'), findsOneWidget);
    expect((await repository.load()).chats, isEmpty);
  });

  test('relaunch restores a meal card, its saved state and the active chat',
      () async {
    final disk = MemoryMealLogStorage();
    CoachChatRepository open() => CoachChatRepository(open: () async => disk);
    final plan = MealPlanPreview.fromJson(toolPlan(), id: 'saved-plan');
    final chat = CoachChat(
      id: 'meal-chat',
      updatedAt: DateTime.now(),
      savedPlanId: plan.id,
      messages: [
        const CoachMessage(id: 3, role: CoachRole.user, text: 'Plan my lunch'),
        CoachMessage(
            id: 4,
            role: CoachRole.assistant,
            text: 'Lunch is ready.',
            plan: plan),
      ],
    );
    await open().save(
        (activeId: chat.id, handledJobId: 'completed-job', chats: [chat]));
    final plans = TestBackgroundPlans();
    final coach = CoachController(FakeClient(),
        chatRepository: open(), backgroundPlans: plans);
    addTearDown(coach.dispose);
    addTearDown(plans.jobs.close);
    await tick();

    plans.jobs.add(CoachPlanJob(
        id: 'completed-job',
        message: 'Plan my lunch',
        mode: 'free',
        phase: CoachPlanPhase.ready,
        expiresAt: DateTime.now()));
    await tick();
    expect(coach.messages, hasLength(2));
    expect(coach.currentPlan?.meals.first.id, plan.meals.first.id);
    expect(coach.currentPlan?.totals, plan.totals);
    expect(coach.savedPlanId, plan.id);
    expect(coach.activeChatId, chat.id);
  });

  test('pending work resumes inside the same archived conversation once',
      () async {
    final disk = MemoryMealLogStorage();
    final repository = CoachChatRepository(open: () async => disk);
    final plans = TestBackgroundPlans();
    final h = ToolHarness();
    final request = <String, Object?>{
      'requestId': 'queued-plan',
      'message': 'Plan my meals today',
      'planningMode': 'free',
    };
    final chat = CoachChat(
        id: 'ongoing-chat',
        updatedAt: DateTime.now(),
        pendingJobId: 'queued-plan',
        messages: const [
          CoachMessage(
              id: 1, role: CoachRole.user, text: 'Plan my meals today'),
          CoachMessage(
              id: 2, role: CoachRole.assistant, text: 'How should I plan?'),
          CoachMessage(id: 3, role: CoachRole.user, text: 'Plan Freely'),
          CoachMessage(
              id: 4,
              role: CoachRole.assistant,
              text: '',
              state: CoachMessageState.pending),
        ]);
    await repository
        .save((activeId: chat.id, handledJobId: null, chats: [chat]));
    final coach = CoachController(h.client,
        chatRepository: repository,
        backgroundPlans: plans,
        turnService: h.coach.turnService);
    addTearDown(coach.dispose);
    addTearDown(h.coach.dispose);
    addTearDown(plans.jobs.close);

    await tick();
    plans.jobs.add(plans.job(request, CoachPlanPhase.queued));
    await tick();
    final finished = plans.job(request, CoachPlanPhase.ready,
        result: response(request, plan: toolPlan()));
    plans.jobs.add(finished);
    await tick();
    await coach.flushChatHistory();
    plans.jobs.add(finished);
    await tick();
    expect(coach.messages.map((m) => m.id), [1, 2, 3, 4]);
    expect(coach.busy, isFalse);
    expect(coach.currentPlan, isNotNull);
    expect((await repository.load()).handledJobId, 'queued-plan');
  });
}
