import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/meal_schedule_event.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/ai_coach/services/meal_adjustment_intent.dart';

// Mirrored server-side. A stated meal/break time is enough intent; requiring
// a command such as "move" loses both the request and its clarification context.
bool _isMealTimeStatement(String input) {
  final text = input.toLowerCase().trim().replaceAll('\u2019', "'");
  const meal = r'(?:breakfast|lunch|dinner|snack)(?:\s+(?:break|time))?';
  const clock = r'(?:\d{1,2}(?::\d{1,2})?\s*(?:am|pm)?|noon|midnight)\b';
  const relation =
      r"(?:(?:(?:is|will be|starts?)\s+)?at|(?:(?:isn't|is not|won't be|will not be)\s+)?until)";
  return RegExp('^(?:(?:my|the)\\s+)?(?:$meal|break)\\s+$relation\\s+$clock')
          .hasMatch(text) ||
      RegExp("^i\\s+(?:can't|cannot)\\s+(?:eat|have|take)\\s+(?:my\\s+)?$meal\\s+until\\s+$clock")
          .hasMatch(text) ||
      RegExp('^i\\s+can only\\s+(?:eat|have|take)\\s+(?:my\\s+)?$meal\\s+at\\s+$clock')
          .hasMatch(text);
}

bool isMealPlanScheduleAdjustment(String input, MealPlanPreview? plan) {
  if (plan == null) return false;
  final text = input.toLowerCase().trim();
  if (RegExp(
          r'^\b(?:what|how|why|is|are|does|do|should|would)\b|\bmeal plans?\b|\bplan (?:my )?meals\b')
      .hasMatch(text)) {
    return false;
  }
  if (_isMealTimeStatement(text)) return true;
  final slot = RegExp(r'\b(?:breakfast|lunch|dinner|snack)\b').hasMatch(text);
  final command =
      text.replaceFirst(RegExp(r'^(?:please )?(?:(?:can|could) you )?'), '');
  if (RegExp(r'^(?:move|make|shift|reschedule)\b').hasMatch(command) &&
      RegExp(r'\b(?:earlier|later|before|after)\b').hasMatch(text)) {
    return true;
  }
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
      RegExp(r'\b(?:workout|work out|gym|class|meeting|shift|work)\b')
          .hasMatch(text) &&
      RegExp(r'\b(?:at|from|earlier|later|before|after)\b').hasMatch(text);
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

String _clockFromMinutes(int value) =>
    '${(value ~/ 60).toString().padLeft(2, '0')}:${(value % 60).toString().padLeft(2, '0')}';

/// Infer an omitted meridiem only from another explicit time and same-day
/// chronology. Bare "7 to 8" and overnight/inconsistent ranges still clarify.
MealScheduleEvent? parseMealScheduleEvent(String input, {String? meridiem}) {
  const token = r'(?:noon|midnight|\d{1,2}(?::\d{1,2})?\s*(?:am|pm)?)';
  final range = RegExp(
          '\\bfrom\\s+($token)\\s+(?:to|until|through|[-–])\\s+($token)\\b',
          caseSensitive: false)
      .allMatches(input)
      .toList();
  if (range.length != 1) return null;
  final text = input.toLowerCase();
  final type = RegExp(r'\b(?:workout|work out|gym)\b').hasMatch(text)
      ? 'workout'
      : RegExp(r'\bclass\b').hasMatch(text)
          ? 'class'
          : RegExp(r'\bmeeting\b').hasMatch(text)
              ? 'meeting'
              : RegExp(r'\b(?:work|shift)\b').hasMatch(text)
                  ? 'work'
                  : null;
  if (type == null) return null;
  String? clock(String value) =>
      parseMealTime(value) ??
      (meridiem == null ? null : parseMealTime('$value $meridiem'));
  List<int> candidates(String value) {
    final parsed = clock(value);
    if (parsed != null) return [mealTimeMinutes(parsed)];
    if (!RegExp(r'^\d{1,2}(?::\d{1,2})?$').hasMatch(value.trim())) return [];
    return ['am', 'pm']
        .map((suffix) => parseMealTime('$value $suffix'))
        .whereType<String>()
        .map(mealTimeMinutes)
        .toList();
  }

  final first = range.single[1]!.trim(), last = range.single[2]!.trim();
  final explicitStart = clock(first), explicitEnd = clock(last);
  if (explicitStart == null && explicitEnd == null) return null;
  final starts = candidates(first), ends = candidates(last);
  final ordered = <(int, int)>[
    for (final start in starts)
      for (final end in ends)
        if (end > start) (start, end)
  ]..sort((a, b) => (a.$2 - a.$1).compareTo(b.$2 - b.$1));
  if (ordered.isEmpty) return null;
  final (start, end) = ordered.first;
  final home = RegExp(
          '\\b(?:get|come|arrive|return|am|be)\\s+(?:back\\s+)?home\\s*(?:(?:at|around|by)\\s+)?($token)\\b',
          caseSensitive: false)
      .firstMatch(input);
  // An extra event/alternative time must clarify, rather than being ignored.
  if (RegExp('\\b$token\\b', caseSensitive: false).allMatches(input).length !=
      (home == null ? 2 : 3)) {
    return null;
  }
  var available = end;
  if (home != null) {
    final options = candidates(home[1]!.trim())
        .where((value) => value >= end)
        .toList()
      ..sort();
    if (options.isEmpty) return null;
    available = options.first;
  }
  return MealScheduleEvent(
      type: type,
      startTime: _clockFromMinutes(start),
      endTime: _clockFromMinutes(end),
      availableAfterTime: _clockFromMinutes(available));
}

class MealScheduleResolution {
  const MealScheduleResolution(
      {this.targetIds = const {},
      this.time,
      this.eventTime,
      this.event,
      this.times = const {},
      this.workout = false,
      this.direction,
      this.question});
  final Set<String> targetIds;
  final MealScheduleEvent? event;
  final Map<String, String> times;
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
      if ((times.isNotEmpty && times[meal.id] != updated) ||
          (time != null && updated != time) ||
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

MealScheduleResolution _resolveRange(
    String message, MealPlanPreview plan, String? clarification) {
  final suffix = clarification != null &&
          RegExp(r'^\s*(?:am|pm)\s*$', caseSensitive: false)
              .hasMatch(clarification)
      ? clarification.trim()
      : null;
  final event = parseMealScheduleEvent(message, meridiem: suffix);
  if (event == null) {
    return const MealScheduleResolution(
        question:
            'What are the event start, end and home times? Please include AM or PM and use the same day.');
  }
  final text = message.toLowerCase();
  final slots = ['breakfast', 'lunch', 'dinner', 'snack']
      .where((slot) => RegExp('\\b$slot\\b').hasMatch(text))
      .toSet();
  final direction =
      RegExp(r'\b(earlier|later|before|after)\b').firstMatch(text)?.group(1);
  final start = mealTimeMinutes(event.startTime),
      available = mealTimeMinutes(event.availableAfterTime);
  final workout = event.type == 'workout';
  final times = <String, String>{};
  for (final meal in plan.meals) {
    if (meal.time == null && !slots.contains(meal.slot)) continue;
    final old = meal.time == null ? null : mealTimeMinutes(meal.time!);
    final snack = workout && meal.slot == 'snack';
    final necessary = slots.isNotEmpty
        ? slots.contains(meal.slot)
        : snack
            ? old != null &&
                old >= start - 270 &&
                old < available &&
                !(old >= start - 120 && old <= start - 30)
            : old != null && old >= start - 30 && old < available;
    if (!necessary) continue;
    final before = direction == 'before' ||
        direction == 'earlier' ||
        (direction == null && snack);
    var changed = before ? start - 90 : available;
    if (direction == 'later' && old != null && changed <= old) {
      changed = old + 30;
    }
    if (direction == 'earlier' && old != null && changed >= old) {
      changed = old - 30;
    }
    if (changed < 0 || changed >= 1440) {
      return const MealScheduleResolution(
          question: 'What same-day meal time works around that event?');
    }
    if (changed != old) times[meal.id] = _clockFromMinutes(changed);
  }
  if (times.isEmpty ||
      plan.meals
              .where((meal) => times.containsKey(meal.id))
              .map((meal) => meal.date)
              .toSet()
              .length >
          1) {
    return MealScheduleResolution(
        question: times.isEmpty && ['earlier', 'later'].contains(direction)
            ? 'Which meal would you like me to move $direction?'
            : 'Which meal would you like me to adjust?');
  }
  return MealScheduleResolution(
      targetIds: times.keys.toSet(),
      times: Map.unmodifiable(times),
      event: event,
      eventTime: event.startTime,
      workout: workout,
      direction: direction);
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
  if (RegExp(r'\bfrom\b', caseSensitive: false).hasMatch(message)) {
    return _resolveRange(message, plan, clarification);
  }
  final event = !_isMealTimeStatement(message) &&
      RegExp(r'\b(?:workout|work out|gym|class|meeting)\b|^i\b.*\b(?:shift|work)\b')
          .hasMatch(text);
  final workout = RegExp(r'\b(?:workout|work out|gym)\b').hasMatch(text);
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
      RegExp(r'\b(?:workout|work out|gym)\b').hasMatch(text)) {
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
    return MealScheduleResolution(
        question: targets.isEmpty && ['earlier', 'later'].contains(direction)
            ? 'Which meal would you like me to move $direction?'
            : 'Which meal would you like me to adjust?');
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
