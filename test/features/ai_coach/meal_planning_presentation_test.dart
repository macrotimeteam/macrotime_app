import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/presentation/meal_details_screen.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_preview_card.dart';
import 'package:macro_time/features/ai_coach/widgets/planning_status.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show ConversationFixture, FakeClient;
import 'meal_plan_controller_test.dart' show FakeMealPlans;
import 'meal_preview_test.dart' show planFixture, previewFixture;

Widget host(Widget child, {bool disable = false, bool accessible = false}) =>
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              disableAnimations: disable, accessibleNavigation: accessible),
          child: child!),
      home: Scaffold(body: child),
    );

Finder reveal(String id) => find.byKey(ValueKey('meal-reveal-$id'));
double offset(WidgetTester tester, String id) =>
    tester.widget<FractionalTranslation>(reveal(id)).translation.dx;
double opacity(WidgetTester tester, String id) => tester
    .widget<Opacity>(
        find.ancestor(of: reveal(id), matching: find.byType(Opacity)).first)
    .opacity;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  testWidgets(
      'cards reveal from the left in order and settle with 400ms stagger',
      (tester) async {
    final root = planFixture();
    final third = planFixture()['meals'][0];
    third['name'] = 'Dinner bowl';
    third['slot'] = 'dinner';
    third['time'] = '18:30';
    root['meals'].add(third);
    final plan = MealPlanPreview.fromJson(root, id: 'reveal');
    await tester.pumpWidget(
        host(SingleChildScrollView(child: MealPlanReview(plan: plan))));
    expect(offset(tester, 'reveal-0'), -1);
    expect(offset(tester, 'reveal-1'), -1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(offset(tester, 'reveal-0'), inExclusiveRange(-1, 0));
    expect(opacity(tester, 'reveal-0'), inExclusiveRange(0, 1));
    expect(opacity(tester, 'reveal-1'), 0);
    await tester.pump(const Duration(milliseconds: 50));
    expect(opacity(tester, 'reveal-0'), closeTo(1, .001));
    await tester.pump(const Duration(milliseconds: 130));
    expect(offset(tester, 'reveal-0'), closeTo(0, .001));
    expect(offset(tester, 'reveal-1'), -1);
    await tester.pump(const Duration(milliseconds: 220));
    expect(offset(tester, 'reveal-1'), inExclusiveRange(-1, 0));
    expect(offset(tester, 'reveal-2'), -1);
    await tester.pump(const Duration(milliseconds: 400));
    expect(offset(tester, 'reveal-2'), inExclusiveRange(-1, 0));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      expect(offset(tester, 'reveal-$i'), 0);
      expect(opacity(tester, 'reveal-$i'), 1);
    }
  });
  for (final accessible in [false, true]) {
    testWidgets(
        '${accessible ? 'accessible navigation' : 'disabled animations'} reveals all cards immediately',
        (tester) async {
      await tester.pumpWidget(host(
          SingleChildScrollView(child: MealPlanReview(plan: previewFixture())),
          disable: !accessible,
          accessible: accessible));
      expect(offset(tester, 'test-plan-0'), 0);
      expect(offset(tester, 'test-plan-1'), 0);
      expect(opacity(tester, 'test-plan-1'), 1);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  }
  testWidgets(
      'keyboard, unrelated rebuilds and returning from details do not replay reveal',
      (tester) async {
    Widget app(String id) => host(SingleChildScrollView(
        child: MealPlanReview(
            plan: MealPlanPreview.fromJson(planFixture(), id: id))));
    await tester.pumpWidget(app('stable'));
    await tester.pumpAndSettle();
    final state = tester.state(find.byType(MealPlanReview));
    await tester.pumpWidget(app('stable'));
    expect(tester.state(find.byType(MealPlanReview)), same(state));
    expect(offset(tester, 'stable-1'), 0);
    tester.view.viewInsets = const FakeViewPadding(bottom: 150);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(offset(tester, 'stable-1'), 0);
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.tap(find.text('Greek Yogurt Protein Bowl'));
    await tester.pumpAndSettle();
    expect(find.byType(MealDetailsScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(MealPlanReview)), same(state));
    expect(offset(tester, 'stable-1'), 0);
    await tester.pumpWidget(app('new-plan'));
    expect(offset(tester, 'new-plan-0'), -1);
    await tester.pumpAndSettle();
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets(
        '85% width remains left aligned, compact and safe for long names at ${scale}x text',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final root = planFixture();
      final name =
          ('A long meal name with roasted vegetables and quinoa ' * 3).trim();
      root['meals'][0]['name'] = name;
      await tester.pumpWidget(host(SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: MealPlanReview(
              plan: MealPlanPreview.fromJson(root, id: 'compact')))));
      await tester.pumpAndSettle();
      final review = tester.getRect(find.byType(MealPlanReview));
      final card = tester.getRect(find.byType(MealPreviewCard).first);
      expect(card.width, closeTo(review.width * .85, .01));
      expect(card.left, closeTo(review.left, .01));
      expect(review.right - card.right, greaterThan(30));
      final title = tester.widget<Text>(find.text(name));
      expect(title.maxLines, scale == 1 ? 2 : isNull);
      expect(title.overflow,
          scale == 1 ? TextOverflow.ellipsis : TextOverflow.visible);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text(name));
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(find.byType(MealDetailsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('scrolling a completed plan out of view keeps its reveal state',
      (tester) async {
    final plan = previewFixture();
    final coach = ConversationFixture([
      CoachMessage(id: 0, role: CoachRole.assistant, text: '', plan: plan),
      for (var i = 1; i <= 24; i++)
        CoachMessage(
            id: i,
            role: i.isEven ? CoachRole.user : CoachRole.assistant,
            text: 'Later conversation message $i. ' * 3),
    ]);
    addTearDown(coach.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: coach)));
    await tester.pumpAndSettle();
    final state = tester.state(find.byType(MealPlanReview));
    final scrollable = find
        .descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Your meal preview'), -250,
        scrollable: scrollable);
    await tester.pump();
    expect(tester.state(find.byType(MealPlanReview)), same(state));
    expect(offset(tester, 'test-plan-0'), 0);
    expect(offset(tester, 'test-plan-1'), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'safe planning copy rotates every five seconds then holds neutral activity',
      (tester) async {
    await tester.pumpWidget(host(const PlanningStatus()));
    expect(find.text(PlanningStatus.messages.first), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pump(const Duration(milliseconds: 4999));
    expect(find.text(PlanningStatus.messages[1]), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text(PlanningStatus.messages[1]), findsOneWidget);
    expect(find.text(PlanningStatus.messages.first), findsNothing);
    for (var i = 2; i < PlanningStatus.messages.length; i++) {
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(PlanningStatus.messages[i]), findsOneWidget);
    }
    await tester.pump(const Duration(seconds: 30));
    expect(find.text(PlanningStatus.holdingMessage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('reduced motion keeps readable status rotation without pulsing',
      (tester) async {
    await tester.pumpWidget(host(const PlanningStatus(), disable: true));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text(PlanningStatus.messages[1]), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'recovery changes product copy; success stops planning status and starts cards',
      (tester) async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(), mealPlanService: plans);
    addTearDown(coach.dispose);
    await tester
        .pumpWidget(host(AiCoachScreen(controller: coach), disable: true));
    coach.send('plan my meals today');
    await tester.pump();
    expect(find.text(PlanningStatus.messages.first), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text(PlanningStatus.messages[1]), findsOneWidget);
    plans.pending[0]
        .completeError(const CoachFailure('Temporary', retryable: true));
    await tester.pump();
    await tester.pump();
    expect(find.text('Refining your meal plan…'), findsOneWidget);
    expect(find.text('Response incomplete'), findsNothing);
    await tester.pump(const Duration(milliseconds: 900));
    plans.complete(1);
    await tester.pumpAndSettle();
    expect(find.byType(PlanningStatus), findsNothing);
    expect(find.byType(MealPlanReview), findsOneWidget);
    await tester.pump(const Duration(minutes: 3));
    expect(find.byType(PlanningStatus), findsNothing);
    expect(plans.requests.length, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'final failure removes status; manual retry restarts at the first status',
      (tester) async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(), mealPlanService: plans);
    addTearDown(coach.dispose);
    await tester
        .pumpWidget(host(AiCoachScreen(controller: coach), disable: true));
    coach.send('plan my meals today');
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      plans.pending[i]
          .completeError(const CoachFailure('Temporary', retryable: true));
      await tester.pump();
      await tester.pump();
      if (i < 2) await tester.pump(Duration(milliseconds: i == 0 ? 900 : 1800));
    }
    expect(find.byType(PlanningStatus), findsNothing);
    expect(find.text('Response incomplete'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(plans.requests.length, 3);
    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(find.text(PlanningStatus.messages.first), findsOneWidget);
    expect(coach.messages.length, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'leaving Coach cancels status animation, timers and pending retries',
      (tester) async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(), mealPlanService: plans);
    addTearDown(coach.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: coach)));
    coach.send('plan my meals today');
    await tester.pump();
    await tester
        .pumpWidget(host(AiCoachScreen(controller: coach, active: false)));
    await tester.pump();
    expect(find.byType(PlanningStatus), findsNothing);
    await tester.pump(const Duration(minutes: 3));
    plans.complete(0);
    await tester.pumpAndSettle();
    expect(coach.messages.last.plan, isNull);
    expect(coach.messages.first.state, CoachMessageState.complete);
    expect(plans.requests.length, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('normal chat never mounts meal-planning status', (tester) async {
    final client = FakeClient();
    final coach = CoachController(client, mealPlanService: FakeMealPlans());
    addTearDown(coach.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: coach)));
    coach.send('What is fiber?');
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(find.byType(PlanningStatus), findsNothing);
    expect(find.text('Thinking…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'Stop response removes planning activity and preserves a complete user bubble',
      (tester) async {
    final plans = FakeMealPlans();
    final coach = CoachController(FakeClient(), mealPlanService: plans);
    addTearDown(coach.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: coach)));
    coach.send('plan my meals today');
    await tester.pump();
    await tester.tap(find.text('Stop response'));
    await tester.pumpAndSettle();
    expect(find.byType(PlanningStatus), findsNothing);
    await tester.pump(const Duration(seconds: 30));
    expect(plans.requests.length, 1);
    expect(coach.messages.first.state, CoachMessageState.complete);
    expect(coach.messages.last.state, CoachMessageState.failed);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
