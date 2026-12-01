import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/coach_turn_service.dart';
import 'package:macro_time/features/ai_coach/services/firebase_coach_client.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_failures.dart';

enum CoachPlanNotification { enabled, permissionDenied, unavailable }

enum CoachPlanPhase { queued, running, ready, kitchenEmpty, failed }

class CoachPlanJob {
  const CoachPlanJob(
      {required this.id,
      required this.message,
      required this.mode,
      required this.phase,
      required this.expiresAt,
      this.baseVersion,
      this.basePlan,
      this.result,
      this.expectedVersions,
      this.failure});

  factory CoachPlanJob.fromJson(Map<String, dynamic> data) => CoachPlanJob(
        id: data['requestId'] as String,
        message: data['message'] as String,
        mode: data['mode'] as String,
        phase: CoachPlanPhase.values.byName(data['phase'] as String),
        expiresAt:
            DateTime.fromMillisecondsSinceEpoch(data['expiresAt'] as int),
        baseVersion: data['baseVersion'] as String?,
        basePlan: data['basePlan'] == null
            ? null
            : MealPlanPreview.fromToolResult(data['basePlan'],
                id: data['baseVersion'] as String,
                goals: MealPlanningGoals.fromJson(data['baseGoals']),
                temporaryGoals: data['baseTemporaryGoals'] == true),
        result: data['result'],
        expectedVersions:
            (data['expectedVersions'] as Map?)?.cast<String, String?>(),
        failure: data['failure'] as String?,
      );

  final String id, message, mode;
  final CoachPlanPhase phase;
  final DateTime expiresAt;
  final String? baseVersion, failure;
  final MealPlanPreview? basePlan;
  final Object? result;
  final Map<String, String?>? expectedVersions;

  bool get pending =>
      phase == CoachPlanPhase.queued || phase == CoachPlanPhase.running;

  CoachTurnResult readResult(MealPlanPreview? previous) =>
      CoachTurnResult.parse(
          result,
          {
            'requestId': id,
            'current': {'versionId': baseVersion},
            if (mode == 'turn') 'localMeals': const [],
            if (mode == 'turn') 'restoredBackgroundTurn': previous == null,
          },
          previous);
}

abstract interface class BackgroundCoachPlans {
  Stream<CoachPlanJob?> watch();
  Future<void> start(Map<String, Object?> request);
  Future<void> retire(String requestId);
  Future<CoachPlanNotification> registerNotification(String requestId,
      {required bool requestPermission});
}

class CoachPlanAlreadyRunning extends CoachFailure {
  const CoachPlanAlreadyRunning()
      : super('Coach is already working on your meal plan.');
}

class FirebaseBackgroundCoachPlans implements BackgroundCoachPlans {
  static bool get supportsNotifications =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  static bool opensCoach(RemoteMessage? message) =>
      message?.data['type'] == 'coach_plan_ready';

  static FirebaseFunctions get _functions =>
      FirebaseFunctions.instanceFor(region: 'us-central1');

  @override
  Stream<CoachPlanJob?> watch() {
    StreamSubscription<User?>? auth;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? job;
    var ownerEpoch = 0;
    late final StreamController<CoachPlanJob?> stream;
    stream = StreamController<CoachPlanJob?>(
      onListen: () async {
        try {
          await FirebaseCoachClient.initialize();
          if (stream.isClosed || !stream.hasListener) return;
          auth = FirebaseAuth.instance.authStateChanges().listen((user) {
            final epoch = ++ownerEpoch;
            job?.cancel();
            if (epoch > 1) stream.add(null);
            if (user == null) return;
            job = FirebaseFirestore.instance
                .collection('users')
                .doc(user.uid)
                .collection('coach_planning')
                .doc('latest')
                .snapshots()
                .listen((snapshot) {
              if (epoch != ownerEpoch || !stream.hasListener) return;
              final data = snapshot.data();
              if (data == null) return;
              try {
                stream.add(CoachPlanJob.fromJson(data));
              } catch (error, stack) {
                stream.addError(error, stack);
              }
            }, onError: stream.addError);
          }, onError: stream.addError);
        } catch (error, stack) {
          if (stream.hasListener) stream.addError(error, stack);
        }
      },
      onCancel: () async {
        ++ownerEpoch;
        await auth?.cancel();
        await job?.cancel();
      },
    );
    return stream.stream;
  }

  @override
  Future<void> start(Map<String, Object?> request) async {
    await FirebaseCoachClient.prepareFirebase();
    try {
      await _functions
          .httpsCallable('startCoachMealPlan',
              options:
                  HttpsCallableOptions(timeout: const Duration(seconds: 20)))
          .call(request);
    } on FirebaseFunctionsException catch (error) {
      if (error.code == 'already-exists') throw const CoachPlanAlreadyRunning();
      throw mealPlanFirebaseFailure(error, adjustment: false);
    }
  }

  @override
  Future<void> retire(String requestId) async {
    await _functions
        .httpsCallable('retireCoachMealPlan')
        .call({'requestId': requestId});
  }

  @override
  Future<CoachPlanNotification> registerNotification(String requestId,
      {required bool requestPermission}) async {
    if (!supportsNotifications) return CoachPlanNotification.unavailable;
    final messaging = FirebaseMessaging.instance;
    var settings = await messaging.getNotificationSettings();
    bool allowed() =>
        settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
    // Android also reports "denied" before the initial permission prompt.
    if (requestPermission && !allowed()) {
      settings = await messaging.requestPermission();
    }
    if (!allowed()) return CoachPlanNotification.permissionDenied;

    // Apple may take a moment to register the device after a permission grant.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      for (var attempt = 0; await messaging.getAPNSToken() == null; attempt++) {
        if (attempt == 24) return CoachPlanNotification.unavailable;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    final token = await messaging.getToken();
    if (token == null) return CoachPlanNotification.unavailable;
    final registration = await _functions
        .httpsCallable('registerCoachPlanNotification')
        .call({'requestId': requestId, 'token': token});
    return (registration.data as Map)['registered'] == true
        ? CoachPlanNotification.enabled
        : CoachPlanNotification.unavailable;
  }
}
