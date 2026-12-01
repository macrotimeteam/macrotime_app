import 'package:cloud_functions/cloud_functions.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';

/// Fixed product copy only: provider messages, codes and unknown details never
/// become user text. Codes remain internal inputs to this mapping.
CoachFailure mealPlanFailure(CoachFailureReason reason,
        {bool retryable = false, bool adjustment = true}) =>
    CoachFailure(
        switch (reason) {
          CoachFailureReason.timeout => adjustment
              ? 'The meal update took too long.'
              : 'Meal planning took too long.',
          CoachFailureReason.invalidStructure =>
            'I got an invalid meal update from the AI.',
          CoachFailureReason.semanticTarget =>
            "I couldn't confidently identify which meal to change.",
          CoachFailureReason.macroTargets =>
            "I couldn't get all four macros within 98–102% of your targets.",
          CoachFailureReason.scheduleParsing =>
            "I couldn't understand the meal timing from that schedule.",
          CoachFailureReason.connection =>
            'I temporarily lost connection to the meal-planning service.',
          CoachFailureReason.authentication =>
            'Your MacroTime session needs to be signed in again.',
          CoachFailureReason.categoryExclusion =>
            'The replacement still contained a food you asked to avoid.',
          CoachFailureReason.unavailable =>
            'The meal-planning service is currently unavailable.',
          CoachFailureReason.unknown =>
            'The meal-planning service could not complete this request.',
        },
        retryable: retryable,
        reason: reason);

CoachFailure mealPlanFirebaseFailure(FirebaseFunctionsException error,
    {bool adjustment = true}) {
  final details = error.details;
  final detail = details is Map ? details['reason'] : null;
  final reason = switch (detail) {
    'macro-targets-not-met' => CoachFailureReason.macroTargets,
    'semantic-target-invalid' => CoachFailureReason.semanticTarget,
    'category-exclusion-not-met' => CoachFailureReason.categoryExclusion,
    'schedule-parse-failed' => CoachFailureReason.scheduleParsing,
    'unreadable-response' => CoachFailureReason.invalidStructure,
    _ => switch (error.code) {
        'unauthenticated' => CoachFailureReason.authentication,
        'deadline-exceeded' => CoachFailureReason.timeout,
        'unavailable' ||
        'network-request-failed' =>
          CoachFailureReason.connection,
        'invalid-argument' => CoachFailureReason.unknown,
        'not-found' ||
        'permission-denied' ||
        'failed-precondition' =>
          CoachFailureReason.unavailable,
        _ => CoachFailureReason.unknown,
      },
  };
  if (detail == 'kitchen-empty') {
    return const CoachFailure(
        'Your Kitchen is empty. Would you like to Plan Freely?');
  }
  if (error.code == 'resource-exhausted') {
    final minutes = details is Map ? details['retryAfterMinutes'] : null;
    if (detail == 'coach-search-limit' &&
        minutes is int &&
        minutes >= 1 &&
        minutes <= 60) {
      final unit = minutes == 1 ? 'minute' : 'minutes';
      return CoachFailure(
          'Coach reached its hourly food lookup limit. Try again in $minutes $unit.');
    }
    return const CoachFailure('Coach is busy. Please try again later.');
  }
  return mealPlanFailure(reason,
      adjustment: adjustment,
      retryable: const [
        'unavailable',
        'deadline-exceeded',
        'internal',
        'network-request-failed'
      ].contains(error.code));
}
