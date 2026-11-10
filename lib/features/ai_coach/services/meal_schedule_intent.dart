import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/ai_coach/services/meal_adjustment_intent.dart';

bool isMealPlanScheduleAdjustment(String input, MealPlanPreview? plan) {
  if (plan == null) return false;
  final text = input.toLowerCase().trim();
  if (RegExp(
          r'^\b(?:what|how|why|is|are|does|do|should|would)\b|\bmeal plans?\b|\bplan (?:my )?meals\b')
      .hasMatch(text)) {
    return false;
  }
  final slot = RegExp(r'\b(?:breakfast|lunch|dinner|snack)\b').hasMatch(text);
  final command =
      text.replaceFirst(RegExp(r'^(?:please )?(?:(?:can|could) you )?'), '');
  if (slot &&
      RegExp(r'^(?:move|shift|reschedule|schedule|time)\b').hasMatch(command)) {
    return true;
  }
  if (slot &&
      RegExp(r'^(?:make|eat|i need|i want|can i eat|can (?:breakfast|lunch|dinner|snack) be)\b')
          .hasMatch(command) &&
      RegExp(r'\b(?:at|to|before|after|earlier|later|noon)\b|\b(?:breakfast|lunch|dinner|snack)\s+\d')
          .hasMatch(text)) {
    return true;
  }
  return RegExp(r'^i\b').hasMatch(text) &&
      !RegExp(r"^i (?:don't|do not|never)\b").hasMatch(text) &&
      RegExp(r'\b(?:workout|work out|class|meeting|shift|work)\b')
          .hasMatch(text) &&
      RegExp(r'\bat\b|\b(?:earlier|later|before|after)\b').hasMatch(text);
}

/// One common clock expression. Bare 1..12 and 1:00..12:59 require AM/PM;
/// 00/leading-zero hours, 13..23, noon and midnight are unambiguous.
String? parseMealTime(String input) {
  final matches = RegExp(
          r'\b(?:noon|midnight|\d{1,2}(?::\d{1,2})?\s*(?:am|pm)?)\b',
          caseSensitive: false)
      .allMatches(input.trim())
      .toList();
  if (matches.length != 1) return null;
  final token = matches.single.group(0)!.toLowerCase().trim();
  if (token == 'noon') return '12:00';
  if (token == 'midnight') return '00:00';
  final parsed =
      RegExp(r'^(\d{1,2})(?::(\d{1,2}))?\s*(am|pm)?$').firstMatch(token)!;
  var hour = int.parse(parsed[1]!);
  final minute = int.parse(parsed[2] ?? '0'), meridiem = parsed[3];
  if (minute > 59 || hour > 23) return null;
  if (meridiem != null) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (meridiem == 'pm' ? 12 : 0);
  } else if (hour >= 1 && hour <= 12 && !parsed[1]!.startsWith('0')) {
    return null;
  }
  return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

int mealTimeMinutes(String time) =>
    int.parse(time.substring(0, 2)) * 60 + int.parse(time.substring(3));

class MealScheduleResolution {
  const MealScheduleResolution(
      {this.targetIds = const {},
      this.time,
      this.eventTime,
      this.workout = false,
      this.direction,
      this.question});
  final Set<String> targetIds;
  final bool workout;
  final String? time, eventTime, direction, question;
  bool get ready => question == null && targetIds.isNotEmpty;

  /// Checks intended timing as well as patch syntax on both client and server.
  void validateTimes(Object? raw, MealPlanPreview plan) {
    final updates = planList(planObject(raw)['timeUpdates'], plan.meals.length);
    for (final entry in updates) {
      final map = planObject(entry), updated = planText(map['time'], 5);
      if (!RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(updated)) {
        throw const FormatException('Invalid clock time');
      }
      final meal = plan.meals.where((m) => m.id == map['mealId']).firstOrNull;
      if (meal == null || !targetIds.contains(meal.id)) {
        throw const FormatException('Invalid schedule target');
      }
      final minutes = mealTimeMinutes(updated);
      if ((time != null && updated != time) ||
          (direction == 'earlier' &&
              meal.time != null &&
              minutes >= mealTimeMinutes(meal.time!)) ||
          (direction == 'later' &&
              meal.time != null &&
              minutes <= mealTimeMinutes(meal.time!)) ||
          (direction == 'before' &&
              eventTime != null &&
              minutes >= mealTimeMinutes(eventTime!)) ||
          (workout &&
              direction == null &&
              eventTime != null &&
              (meal.slot == 'snack'
                  ? minutes >= mealTimeMinutes(eventTime!)
                  : minutes <= mealTimeMinutes(eventTime!))) ||
          (direction == 'after' &&
              eventTime != null &&
              minutes <= mealTimeMinutes(eventTime!))) {
        throw const FormatException('Time update contradicts request');
      }
    }
  }
}

MealScheduleResolution resolveMealSchedule(String message, MealPlanPreview plan,
    {String? clarification}) {
  final text = message.toLowerCase();
  if (!isMealPlanScheduleAdjustment(message, plan)) {
    return const MealScheduleResolution(
        question: 'Which meal time would you like to change?');
  }
  if (RegExp(r'\b(?:vegetarian|savory|higher protein|lower calorie|replace)\b')
      .hasMatch(text)) {
    return const MealScheduleResolution(
        question: 'Please request recipe changes and time changes separately.');
  }
  final event =
      RegExp(r'\b(?:workout|work out|class|meeting)\b|^i\b.*\b(?:shift|work)\b')
          .hasMatch(text);
  final workout = RegExp(r'\b(?:workout|work out)\b').hasMatch(text);
  final originalClock = parseMealTime(message);
  String? clock;
  if (clarification != null &&
      RegExp(r'^\s*(?:am|pm)\s*$', caseSensitive: false)
          .hasMatch(clarification)) {
    final originalTimes =
        RegExp(r'\b\d{1,2}(?::\d{1,2})?\b').allMatches(message).toList();
    if (originalTimes.length == 1) {
      clock = parseMealTime('${originalTimes.single.group(0)} $clarification');
    }
  } else {
    clock = (clarification == null ? null : parseMealTime(clarification)) ??
        parseMealTime(message);
  }
  if (event && originalClock != null) clock = originalClock;
  var direction =
      RegExp(r'\b(earlier|later|before|after)\b').firstMatch(text)?.group(1);
  if (event && clock == null) {
    return const MealScheduleResolution(
        question: 'What time is that event? Please include AM or PM.');
  }
  final slots = ['breakfast', 'lunch', 'dinner', 'snack']
      .where((s) => RegExp('\\b$s\\b').hasMatch(text))
      .toSet();
  var targets =
      plan.meals.where((m) => slots.contains(m.slot)).map((m) => m.id).toSet();
  final clarified = clarification == null
      ? <String>{}
      : mealClarificationTargets(clarification, plan);
  if (clarified.isNotEmpty) {
    targets = slots.isEmpty ? clarified : clarified.intersection(targets);
  } else if (slots.isEmpty &&
      event &&
      RegExp(r'\b(?:workout|work out)\b').hasMatch(text)) {
    final eventMinutes = mealTimeMinutes(clock!);
    targets = plan.meals
        .where((m) {
          if (m.time == null) return false;
          final delta = mealTimeMinutes(m.time!) - eventMinutes;
          return m.slot == 'snack'
              ? delta >= -270 && delta <= 0
              : delta >= -180 && delta <= 180;
        })
        .map((m) => m.id)
        .toSet();
  } else if (slots.isEmpty && event) {
    // A stated class/meeting/work event targets only actual collisions (±30m).
    final at = mealTimeMinutes(clock!);
    targets = plan.meals
        .where((meal) =>
            meal.time != null && (mealTimeMinutes(meal.time!) - at).abs() <= 30)
        .map((meal) => meal.id)
        .toSet();
  }
  if (targets.isEmpty ||
      plan.meals
              .where((m) => targets.contains(m.id))
              .map((m) => m.date)
              .toSet()
              .length >
          1) {
    return const MealScheduleResolution(
        question: 'Which meal would you like me to adjust?');
  }
  if (!event &&
      clock == null &&
      (direction == null || RegExp(r'\d|noon|midnight').hasMatch(text))) {
    return const MealScheduleResolution(
        question: 'What time should that meal be? Please include AM or PM.');
  }
  String? scheduledTime = event
      ? (originalClock != null && clarification != null
          ? parseMealTime(clarification)
          : null)
      : clock;
  if (event && !workout && scheduledTime == null) {
    final before = direction == 'before' || direction == 'earlier';
    var at = mealTimeMinutes(clock!) + (before ? -90 : 90);
    for (final meal in plan.meals
        .where((meal) => targets.contains(meal.id) && meal.time != null)) {
      if (direction == 'later' && at <= mealTimeMinutes(meal.time!)) {
        at = mealTimeMinutes(meal.time!) + 30;
      }
      if (direction == 'earlier' && at >= mealTimeMinutes(meal.time!)) {
        at = mealTimeMinutes(meal.time!) - 30;
      }
    }
    if (at < 0 || at >= 1440) {
      return const MealScheduleResolution(
          question: 'What same-day meal time works around that event?');
    }
    scheduledTime =
        '${(at ~/ 60).toString().padLeft(2, '0')}:${(at % 60).toString().padLeft(2, '0')}';
    direction ??= 'after';
  }
  return MealScheduleResolution(
      targetIds: targets,
      time: scheduledTime,
      eventTime: event ? clock : null,
      workout: event && workout,
      direction: direction);
}
