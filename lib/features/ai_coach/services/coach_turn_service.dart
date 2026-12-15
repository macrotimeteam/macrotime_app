import 'dart:convert';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_coach_client.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_failures.dart';
import 'package:macro_time/features/profile/models/kitchen_equipment_preferences.dart';

abstract interface class CoachTurnService {
  Future<CoachTurnResult> run(
      Map<String, Object?> request, MealPlanPreview? current);
}

enum CoachTurnKind {
  complete,
  conversation,
  clarification,
  planningChoice,
  kitchenEmpty
}

class CoachSessionChanged extends CoachFailure {
  const CoachSessionChanged()
      : super('Your account changed. Start a new Coach request.',
            reason: CoachFailureReason.authentication);
}

class CoachTurnResult {
  const CoachTurnResult(
      {required this.message,
      required this.kind,
      required this.planChanged,
      this.plan,
      this.loggedMeals = const [],
      this.localChanges,
      this.kitchenEquipmentUpdate,
      this.restaurantOrderLogged = false,
      this.focusMealIds = const [],
      this.canAnswerOnDevice = false});
  final String message;
  final CoachTurnKind kind;
  final bool planChanged;
  final bool restaurantOrderLogged;
  final bool canAnswerOnDevice;
  final MealPlanPreview? plan;
  final List<String> focusMealIds;
  final List<MealPreview> loggedMeals;
  final Map<String, dynamic>? localChanges;
  final ({
    KitchenEquipmentPreferences? previous,
    KitchenEquipmentPreferences next
  })? kitchenEquipmentUpdate;

  factory CoachTurnResult.parse(
      Object? raw, Map<String, Object?> request, MealPlanPreview? current) {
    final root = planObject(raw);
    final currentVersion = request['current'] as Map?;
    if (utf8.encode(jsonEncode(raw)).length > 160000 ||
        root['schemaVersion'] != 1 ||
        root['requestId'] != request['requestId'] ||
        root['baseVersion'] != currentVersion?['versionId'] ||
        root['planChanged'] is! bool ||
        root['temporaryGoals'] is! bool ||
        ![
          'complete',
          'conversation',
          'clarification',
          'planningChoice',
          'kitchenEmpty'
        ].contains(root['kind'])) {
      throw const FormatException('Invalid action result');
    }
    final receipts = root['receipts'];
    if (receipts is! List ||
        receipts.length > 32 ||
        (receipts.isNotEmpty != (root['kind'] == 'complete'))) {
      throw const FormatException('Actions need verified receipts');
    }
    const mutations = {
      'set_meal_times',
      'edit_meals',
      'update_cooking_instructions',
      'adjust_ingredient_portions',
      'recalculate_nutrition',
      'replace_plan',
      'restore_plan',
      'discard_plan'
    };
    final receiptIds = <String>{};
    for (final entry in receipts) {
      final receipt = planObject(entry);
      if (!receiptIds.add(planText(receipt['id'], 100)) ||
          !{
            ...mutations,
            'update_preferences',
            'log_food',
            'log_manual_meal',
            'log_restaurant_food',
            'edit_logged_meal',
            'move_logged_meal',
            'delete_logged_meal'
          }.contains(receipt['tool'])) {
        throw const FormatException('Unknown action receipt');
      }
    }
    final changed = root['planChanged'] as bool;
    if (changed !=
            receipts.any((r) =>
                mutations.contains((r as Map)['tool']) ||
                (r['tool'] == 'log_restaurant_food' &&
                    r['changedPlan'] == true)) ||
        (!changed && root['plan'] != null) ||
        (changed &&
            root['plan'] == null &&
            !receipts.any((r) => (r as Map)['tool'] == 'discard_plan'))) {
      throw const FormatException('Plan change without a matching action');
    }
    final goals = MealPlanningGoals.fromJson(root['goals']);
    final plan = changed && root['plan'] != null
        ? MealPlanPreview.fromToolResult(root['plan'],
            id: request['requestId'] as String,
            goals: goals,
            temporaryGoals: root['temporaryGoals'] as bool,
            previous: current)
        : null;
    final focus = root['focusMealIds'];
    final available = plan ?? (changed ? null : current);
    if (focus is! List ||
        focus.length > 12 ||
        focus.any((id) => !(available?.meals.any((m) => m.id == id) ??
            (request['restoredBackgroundTurn'] == true && id is String)))) {
      throw const FormatException('Invalid focus context');
    }
    final logged = root['loggedMeals'] ?? const [];
    final changes = root['localChanges'];
    if (logged is! List ||
        logged.length > 20 ||
        (changes != null &&
            (root['kind'] != 'complete' || request['localMeals'] == null))) {
      throw const FormatException('Unexpected Meal Log changes');
    }
    ({
      KitchenEquipmentPreferences? previous,
      KitchenEquipmentPreferences next
    })? equipmentUpdate;
    if (root['kitchenEquipmentUpdate'] case final raw?) {
      if (!receipts.any((receipt) => receipt['tool'] == 'update_preferences')) {
        throw const FormatException('Cooking tool update without a receipt');
      }
      final row = planObject(raw);
      equipmentUpdate = (
        previous: row['previous'] == null
            ? null
            : KitchenEquipmentPreferences.fromMap(planObject(row['previous'])),
        next: KitchenEquipmentPreferences.fromMap(planObject(row['next'])),
      );
    }
    return CoachTurnResult(
        message: planText(root['message'], 8000),
        canAnswerOnDevice:
            root['kind'] == 'conversation' && root['canAnswerOnDevice'] == true,
        kitchenEquipmentUpdate: equipmentUpdate,
        restaurantOrderLogged: receipts.isNotEmpty &&
            receipts
                .every((receipt) => receipt['tool'] == 'log_restaurant_food'),
        kind: CoachTurnKind.values.byName(root['kind'] as String),
        planChanged: changed,
        plan: plan,
        loggedMeals: [
          for (final item in logged)
            MealPreview.fromJson(item,
                id: planText(planObject(item)['id'], 200))
        ],
        localChanges: changes == null ? null : planObject(changes),
        focusMealIds:
            available == null ? const [] : List<String>.unmodifiable(focus));
  }
}

class FirebaseCoachTurnService implements CoachTurnService {
  FirebaseCoachTurnService(
      {Future<void> Function()? prepare,
      String? Function()? ownerId,
      Future<Object?> Function(Map<String, Object?>)? transport})
      : _prepare = prepare ?? FirebaseCoachClient.prepareFirebase,
        _ownerId = ownerId ?? _currentOwner,
        _transport = transport ?? _call;
  final Future<void> Function() _prepare;
  final String? Function() _ownerId;
  String? _owner;
  static String? _currentOwner() {
    try {
      return FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  final Future<Object?> Function(Map<String, Object?>) _transport;
  static Future<Object?> _call(Map<String, Object?> request) async =>
      (await FirebaseFunctions.instanceFor(region: 'us-central1')
              .httpsCallable('coachActions',
                  options: HttpsCallableOptions(
                      timeout: const Duration(seconds: 120)))
              .call<Object?>(request))
          .data;

  @override
  Future<CoachTurnResult> run(
      Map<String, Object?> request, MealPlanPreview? current) async {
    try {
      await _prepare();
      final owner = _ownerId();
      if (owner == null || (_owner != null && _owner != owner)) {
        _owner = owner;
        throw const CoachSessionChanged();
      }
      _owner = owner;
      final raw = await _transport(request);
      if (_ownerId() != owner) {
        _owner = _ownerId();
        throw const CoachSessionChanged();
      }
      return CoachTurnResult.parse(raw, request, current);
    } catch (error) {
      if (_owner != null && _ownerId() != _owner) {
        _owner = _ownerId();
        throw const CoachSessionChanged();
      }
      if (error is CoachFailure) rethrow;
      if (error is FirebaseFunctionsException) {
        if (error.code == 'invalid-argument' &&
            request['planningMode'] != null) {
          throw const CoachFailure(
              'The meal-planning service could not accept this planning choice. It may need an update.',
              reason: CoachFailureReason.unavailable);
        }
        if (error.details is Map &&
            error.details['reason'] == 'action-goal-not-met') {
          throw const CoachFailure(
              "I couldn't verify the requested change safely. Your previous plan is unchanged. Please retry.");
        }
        throw mealPlanFirebaseFailure(error);
      }
      if (error is FormatException) {
        throw const CoachFailure(
            'Coach returned an invalid action result. Retry to check the request.');
      }
      throw const CoachFailure(
          'Coach lost connection. Retry this request to check whether any food was logged.');
    }
  }
}
