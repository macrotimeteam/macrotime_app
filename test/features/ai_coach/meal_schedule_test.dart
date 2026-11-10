import 'dart:convert';
import 'dart:io';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_plan_adjustment_kind.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/services/meal_schedule_intent.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import 'package:macro_time/features/ai_coach/widgets/planning_status.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show tick;
import 'meal_plan_adjustment_test.dart'
    show AdjustmentHarness, adjustmentFixture;
import 'meal_planning_presentation_test.dart' show host;

Map<String, Object?> timePatch(
        MealPlanPreview plan, Map<String, String> slots) =>
    {
      'schemaVersion': 1,
      'timeUpdates': [
        for (final m in plan.meals)
          if (slots.containsKey(m.slot))
            <String, Object?>{'mealId': m.id, 'time': slots[m.slot]}
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  final cases = jsonDecode(
      File('test/features/ai_coach/fixtures/meal_schedule_cases.json')
          .readAsStringSync()) as Map;
  final plan = MealPlanPreview.fromJson(adjustmentFixture(), id: 'schedule');
  for (final entry in cases['times'] as List) {
    test('shared time parser: ${entry[0]}',
        () => expect(parseMealTime(entry[0] as String), entry[1]));
  }
  for (final entry in cases['events'] as List) {
    test('shared event parser: ${entry['message']} / ${entry['meridiem']}', () {
      expect(
          parseMealScheduleEvent(entry['message'] as String,
                  meridiem: entry['meridiem'] as String?)
              ?.toJson(),
          entry['event']);
    });
  }
  for (final entry in cases['requests'] as List) {
    test(
        'shared schedule request: ${entry['message']} / ${entry['clarification']}',
        () {
      final message = entry['message'] as String;
      expect(isMealPlanScheduleAdjustment(message, plan), isTrue);
      expect(isMealPlanScheduleAdjustment(message, null), isFalse);
      final resolved = resolveMealSchedule(message, plan,
          clarification: entry['clarification'] as String?);
      if (entry['question'] == true) {
        expect(resolved.ready, isFalse);
        expect(resolved.question, isNotEmpty);
      } else {
        expect(resolved.ready, isTrue);
        expect(
            resolved.targetIds,
            plan.meals
                .where((m) => (entry['slots'] as List).contains(m.slot))
                .map((m) => m.id)
                .toSet());
        expect(resolved.time, entry['time']);
        expect(resolved.eventTime, entry['eventTime']);
        if (entry['times'] != null) {
          expect({
            for (final meal in plan.meals)
              if (resolved.times.containsKey(meal.id))
                meal.slot: resolved.times[meal.id]
          }, entry['times']);
        }
      }
    });
  }
  for (final message in cases['chat'] as List) {
    test(
        'not a schedule edit: $message',
        () => expect(
            isMealPlanScheduleAdjustment(message as String, plan), isFalse));
  }
  test(
      'time patch changes only time; content, identities and original proposal stay intact',
      () {
    final before = jsonEncode(plan.toJson(includeMealIds: true));
    final updated = plan.applyTimeUpdates(timePatch(plan, {'dinner': '20:00'}),
        newId: 'updated', targetIds: {plan.meals.last.id});
    for (var i = 0; i < 3; i++) {
      expect(updated.meals[i], same(plan.meals[i]));
    }
    final dinner = updated.meals.last, original = plan.meals.last;
    expect(dinner.id, original.id);
    expect(dinner.time, '20:00');
    expect(dinner.toJson(), {...original.toJson(), 'time': '20:00'});
    expect(dinner.ingredients, same(original.ingredients));
    expect(dinner.instructions, same(original.instructions));
    expect(dinner.nutrition, same(original.nutrition));
    expect(jsonEncode(plan.toJson(includeMealIds: true)), before);
  });
  final invalid = <String, void Function(Map<String, Object?>)>{
    'version': (r) => r['schemaVersion'] = 2,
    'unknown root': (r) => r['meals'] = [],
    'mixed operation': (r) => r['replacements'] = [],
    'empty': (r) => r['timeUpdates'] = [],
    'unknown ID': (r) => (r['timeUpdates'] as List)[0]['mealId'] = 'unknown',
    'unrelated ID': (r) =>
        (r['timeUpdates'] as List)[0]['mealId'] = plan.meals[0].id,
    'duplicate ID': (r) =>
        (r['timeUpdates'] as List).add((r['timeUpdates'] as List)[0]),
    'too many': (r) =>
        r['timeUpdates'] = List.filled(13, (r['timeUpdates'] as List)[0]),
    'invalid hour': (r) => (r['timeUpdates'] as List)[0]['time'] = '24:00',
    'invalid minute': (r) => (r['timeUpdates'] as List)[0]['time'] = '20:60',
    'non HH:mm': (r) => (r['timeUpdates'] as List)[0]['time'] = '8pm',
    'missing time': (r) => (r['timeUpdates'] as List)[0].remove('time'),
    'date change': (r) => (r['timeUpdates'] as List)[0]['date'] = '2026-11-11',
    'recipe change': (r) =>
        (r['timeUpdates'] as List)[0]['name'] = 'Another dinner',
    'nutrition change': (r) =>
        (r['timeUpdates'] as List)[0]['nutrition'] = {'calories': 1},
  };
  for (final entry in invalid.entries) {
    test('time-only validator rejects ${entry.key} atomically', () {
      final raw = timePatch(plan, {'dinner': '20:00'});
      entry.value(raw);
      expect(
          () => plan.applyTimeUpdates(raw,
              newId: 'updated', targetIds: {plan.meals.last.id}),
          throwsFormatException);
      expect(plan.meals.last.time, '18:30');
    });
  }
  test('same version and incomplete multi-target update fail', () {
    final raw = timePatch(plan, {'dinner': '20:00'});
    expect(
        () => plan.applyTimeUpdates(raw,
            newId: plan.id, targetIds: {plan.meals.last.id}),
        throwsFormatException);
    expect(
        () => plan.applyTimeUpdates(raw,
            newId: 'updated', targetIds: {plan.meals[2].id, plan.meals[3].id}),
        throwsFormatException);
  });
  test(
      'direct request routes to schedule service and creates a typed current plan',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tick();
    final old = h.coach.currentPlan!;
    h.coach.send('Move dinner to 8 PM');
    await tick();
    expect(h.coach.scheduling, isTrue);
    expect(h.client.prompts, isEmpty);
    expect(h.payloads.single['kind'], 'schedule');
    expect(h.coach.currentPlan, same(old));
    h.pending.single.complete(timePatch(old, {'dinner': '20:00'}));
    await tick();
    expect(h.coach.currentPlan!.meals.last.time, '20:00');
    expect(h.coach.messages.where((m) => m.plan != null).map((m) => m.plan),
        [h.coach.currentPlan]);
  });
  test('ambiguous clock retains schedule intent; PM reply continues time patch',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tick();
    final old = h.coach.currentPlan!;
    h.coach.send('Move dinner to 8');
    expect(h.coach.pendingAdjustment!.kind, MealPlanAdjustmentKind.schedule);
    expect(h.coach.messages.last.text, contains('AM or PM'));
    h.coach.send('PM');
    await tick();
    expect(h.payloads.single['message'], 'Move dinner to 8');
    expect(h.payloads.single['clarification'], 'PM');
    h.pending.single.complete(timePatch(old, {'dinner': '20:00'}));
    await tick();
    expect(h.coach.currentPlan!.meals.last.time, '20:00');
  });
  for (final scenario in [
    ["My lunch break isn't until 2", 'PM'],
    ["My break isn't until 2 pm", 'lunch obviously'],
    ["My break isn't until 2 pm", 'chicken breast'],
  ]) {
    test('lunch timing clarification retains original time: $scenario',
        () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tick();
      final old = h.coach.currentPlan!;
      h.coach.send(scenario[0]);
      expect(h.coach.pendingAdjustment!.originalRequest, scenario[0]);
      expect(h.coach.pendingAdjustment!.kind, MealPlanAdjustmentKind.schedule);
      expect(h.payloads, isEmpty);
      h.coach.send(scenario[1]);
      await tick();
      expect(h.payloads.single['kind'], 'schedule');
      expect(h.payloads.single['message'], scenario[0]);
      expect(h.payloads.single['clarification'], scenario[1]);
      expect(h.client.prompts, isEmpty);
      h.pending.single.complete(timePatch(old, {'lunch': '14:00'}));
      await tick();
      expect(h.coach.currentPlan!.meals[1].time, '14:00');
      expect(h.coach.pendingAdjustment, isNull);
    });
  }
  test('workout context changes only nearby snack/dinner times and never foods',
      () async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tick();
    final old = h.coach.currentPlan!;
    h.coach.send('I workout at 7 pm');
    await tick();
    expect(h.coach.scheduling, isTrue);
    expect(h.client.prompts, isEmpty);
    h.pending.single
        .complete(timePatch(old, {'snack': '17:30', 'dinner': '20:15'}));
    await tick();
    final current = h.coach.currentPlan!;
    for (var i = 0; i < 4; i++) {
      expect(current.meals[i].toJson(), {
        ...old.meals[i].toJson(),
        'time': i == 2
            ? '17:30'
            : i == 3
                ? '20:15'
                : old.meals[i].time
      });
      expect(current.meals[i].ingredients, same(old.meals[i].ingredients));
      expect(current.meals[i].nutrition, same(old.meals[i].nutrition));
    }
  });
  for (final message in (cases['chat'] as List).take(5)) {
    test('active timing question never escapes to chat: $message', () async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tick();
      h.coach.send(message as String);
      await tick();
      expect(h.client.prompts, isEmpty);
      expect(h.payloads, isEmpty);
    });
  }
  for (final outcome in ['failure', 'cancel', 'retry']) {
    testWidgets(
        'schedule $outcome keeps current atomic and ignores stale requests',
        (tester) async {
      final h = AdjustmentHarness();
      addTearDown(h.coach.dispose);
      h.seed();
      await tester.pump();
      final old = h.coach.currentPlan!;
      h.coach.send('Move dinner to 8 PM');
      await tester.pump();
      if (outcome == 'cancel') {
        h.coach.cancel();
        h.pending[0].complete(timePatch(old, {'dinner': '20:00'}));
      } else {
        h.pending[0].completeError(FirebaseFunctionsException(
            code: outcome == 'retry' ? 'unavailable' : 'permission-denied',
            message: 'private'));
      }
      await tester.pump();
      expect(h.coach.currentPlan, same(old));
      if (outcome == 'retry') {
        await tester.pump(const Duration(milliseconds: 900));
        expect(h.payloads[1], h.payloads[0]);
        h.pending[1].complete(timePatch(old, {'dinner': '20:00'}));
        await tester.pump();
        expect(h.coach.currentPlan!.meals.last.time, '20:00');
        expect(h.coach.messages.where((m) => m.plan != null).length, 1);
      }
      await tester.pump(const Duration(minutes: 3));
      expect(h.pending.length, outcome == 'retry' ? 2 : 1);
    });
  }
  testWidgets('lunch-break statement changes only lunch card time to 2 PM',
      (tester) async {
    final h = AdjustmentHarness();
    addTearDown(h.coach.dispose);
    h.seed();
    await tester.pump();
    final old = h.coach.currentPlan!;
    await tester
        .pumpWidget(host(AiCoachScreen(controller: h.coach), disable: true));
    await tester.enterText(
        find.byType(TextField), 'My lunch break isn’t until 2 pm');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(h.payloads.single['kind'], 'schedule');
    expect(h.coach.pendingAdjustment, isNull);
    expect(h.client.prompts, isEmpty);
    expect(find.text('Adjusting your meal times…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('Checking your schedule…'), findsOneWidget);
    h.pending.single.complete(timePatch(old, {'lunch': '14:00'}));
    await tester.pumpAndSettle();
    final reviews = tester
        .widgetList<MealPlanReview>(
            find.byType(MealPlanReview, skipOffstage: false))
        .toList();
    expect(reviews.length, 1);
    expect(reviews.where((r) => r.showActions).single.plan,
        same(h.coach.currentPlan));
    for (var i = 0; i < old.meals.length; i++) {
      final updated = h.coach.currentPlan!.meals[i];
      expect(updated.toJson(), {
        ...old.meals[i].toJson(),
        if (old.meals[i].slot == 'lunch') 'time': '14:00',
      });
      expect(updated.id, old.meals[i].id);
      expect(updated.nutrition, same(old.meals[i].nutrition));
      expect(updated.ingredients, same(old.meals[i].ingredients));
      expect(updated.instructions, same(old.meals[i].instructions));
      if (old.meals[i].slot != 'lunch') expect(updated, same(old.meals[i]));
    }
    expect(old.meals[1].time, '12:30');
    await tester.ensureVisible(find.text('Save Meal Plan'));
    await tester.pump();
    expect(find.text('2:00 PM'), findsOneWidget);
    expect(find.text('12:30 PM'), findsNothing);
    expect(find.byType(PlanningStatus), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
