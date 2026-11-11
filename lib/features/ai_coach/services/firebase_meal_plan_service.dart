import 'dart:async';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_coach_client.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_failures.dart';

typedef MealPlanTransport = Future<Object?> Function(Map<String, Object?> data);

class FirebaseMealPlanService implements MealPlanService {
  FirebaseMealPlanService(
      {Future<void> Function()? prepare, MealPlanTransport? transport})
      : _prepare = prepare ?? FirebaseCoachClient.prepareFirebase,
        _transport = transport ?? _call;
  final Future<void> Function() _prepare;
  final MealPlanTransport _transport;
  static Future<Object?> _call(Map<String, Object?> data) async =>
      (await FirebaseFunctions.instanceFor(region: 'us-central1')
              .httpsCallable('coachMealPlanPreview',
                  options: HttpsCallableOptions(
                      timeout: const Duration(seconds: 45)))
              .call<Object?>(data))
          .data;

  @override
  Future<MealPlanPreview> generate(String message,
      {required String localId,
      required DateTime currentDate,
      MealPlanningContext? context,
      MealPlanCancellation? cancellation}) async {
    void checkCancellation() {
      if (cancellation?.cancelled ?? false) {
        throw const CoachFailure('Response stopped. You can retry.');
      }
    }

    try {
      checkCancellation();
      final planning = context ??
          const DefaultMealPlanningContextProvider().loadMealPlanningContext();
      final MealPlanningGoals goals;
      try {
        goals = MealPlanningGoals.fromJson(planning.goals.toJson());
      } on FormatException {
        throw const CoachFailure('Meal planning goals are invalid.');
      }
      await _prepare();
      checkCancellation();
      final raw = await _transport({
        'schemaVersion': 1,
        'message': message,
        'currentDate': calendarDate(currentDate),
        'goals': goals.toJson(),
      });
      checkCancellation();
      return MealPlanPreview.fromJson(raw,
          id: localId, goals: goals, temporaryGoals: planning.temporaryGoals);
    } on CoachFailure {
      rethrow;
    } on FirebaseFunctionsException catch (error) {
      throw mealPlanFirebaseFailure(error, adjustment: false);
    } on FormatException {
      throw mealPlanFailure(CoachFailureReason.invalidStructure,
          retryable: true);
    } on TimeoutException {
      throw mealPlanFailure(CoachFailureReason.timeout,
          adjustment: false, retryable: true);
    } catch (_) {
      throw mealPlanFailure(CoachFailureReason.connection);
    }
  }
}
