import 'dart:async';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_plan_adjustment_kind.dart';
import 'package:macro_time/features/ai_coach/models/meal_target_selection.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/ai_coach/services/meal_schedule_intent.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/meal_adjustment_intent.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';

class FirebaseMealPlanAdjustmentService implements MealPlanAdjustmentService {
  FirebaseMealPlanAdjustmentService(
      {Future<void> Function()? prepare, MealPlanTransport? transport})
      : _prepare = prepare ?? FirebaseCoachClient.prepareFirebase,
        _transport = transport ?? _call;
  final Future<void> Function() _prepare;
  final MealPlanTransport _transport;
  static Future<Object?> _call(Map<String, Object?> data) async =>
      (await FirebaseFunctions.instanceFor(region: 'us-central1')
              .httpsCallable('coachMealPlanAdjust',
                  options: HttpsCallableOptions(
                      timeout: const Duration(seconds: 45)))
              .call<Object?>(data))
          .data;

  @override
  Future<MealPlanPreview> adjust(MealPlanPreview currentPlan, String message,
      {required String localId,
      String? clarification,
      MealPlanAdjustmentKind kind = MealPlanAdjustmentKind.recipe,
      MealPlanCancellation? cancellation}) async {
    void checkCancellation() {
      if (cancellation?.cancelled ?? false) {
        throw const CoachFailure('Response stopped. You can retry.');
      }
    }

    try {
      checkCancellation();
      if (message.trim().isEmpty ||
          message.length > 4000 ||
          (clarification != null &&
              (clarification.trim().isEmpty || clarification.length > 4000))) {
        throw const CoachFailure(
            'Send a short meal adjustment and clarification.');
      }
      final schedule = kind == MealPlanAdjustmentKind.schedule
          ? resolveMealSchedule(message, currentPlan,
              clarification: clarification)
          : null;
      var targets = schedule?.targetIds ??
          mealAdjustmentTargets(message, currentPlan,
              clarification: clarification);
      final semanticSelection = schedule == null &&
          targets.isEmpty &&
          canSelectMealTargetsSemantically(message, currentPlan,
              clarification: clarification);
      if ((targets.isEmpty && !semanticSelection) ||
          (schedule != null && !schedule.ready)) {
        throw CoachFailure(
            schedule?.question ?? 'Which meal would you like me to adjust?');
      }
      await _prepare();
      checkCancellation();
      final raw = await _transport({
        'schemaVersion': 1,
        'message': message,
        if (clarification != null) 'clarification': clarification,
        if (kind == MealPlanAdjustmentKind.schedule) 'kind': 'schedule',
        'currentPlan': currentPlan.toJson(includeMealIds: true),
      });
      checkCancellation();
      if (schedule != null) {
        schedule.validateTimes(raw, currentPlan);
        return currentPlan.applyTimeUpdates(raw,
            newId: localId, targetIds: targets);
      }
      final response = planObject(raw);
      if (semanticSelection) {
        if (response['schemaVersion'] == 1 &&
            response.length == 2 &&
            response['needsClarification'] == true) {
          throw const MealPlanClarification();
        }
        if (response.keys.any((key) => ![
              'schemaVersion',
              'targetMealIds',
              'replacements'
            ].contains(key))) {
          throw const FormatException('Mixed target selection response');
        }
        targets = MealTargetSelection.fromJson({
          'schemaVersion': response['schemaVersion'],
          'targetMealIds': response['targetMealIds'],
        }, currentPlan)
            .targetIds;
      } else if (response.containsKey('targetMealIds') ||
          response.containsKey('needsClarification')) {
        throw const FormatException('Unexpected semantic selection');
      }
      return currentPlan.applyReplacements(raw,
          newId: localId, targetIds: targets);
    } on MealPlanClarification {
      rethrow;
    } on CoachFailure {
      rethrow;
    } on FirebaseFunctionsException catch (error) {
      throw CoachFailure(
          switch (error.code) {
            'not-found' =>
              'Meal plan adjustments are not available on the server yet. Please try again later.',
            'unauthenticated' => 'Sign in to MacroTime to adjust a meal plan.',
            'resource-exhausted' => 'Coach is busy. Please try again later.',
            _ => 'Coach could not update your meal plan. Please retry.',
          },
          retryable: const [
            'unavailable',
            'deadline-exceeded',
            'internal',
            'network-request-failed'
          ].contains(error.code));
    } on FormatException {
      throw const CoachFailure(
          'Coach returned an unreadable meal update. Please retry.',
          retryable: true);
    } on TimeoutException {
      throw const CoachFailure(
          'Updating your meal plan took too long. Please retry.',
          retryable: true);
    } catch (_) {
      throw const CoachFailure(
          'Coach could not update your meal plan. Please retry.');
    }
  }
}
