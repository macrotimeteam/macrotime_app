import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/profile/models/daily_tracking.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';

enum ScheduleKind {
  work('Work Schedule', 'shift', 'work'),
  school('School Schedule', 'class', 'class');

  const ScheduleKind(this.title, this.entry, this.place);
  final String title, entry, place;
}

enum ScheduleRepeat {
  once('One day'),
  thisWeek('This week only'),
  twoWeeks('For two weeks'),
  weekly('Every week');

  const ScheduleRepeat(this.label);
  final String label;
}

enum ScheduleMealTiming {
  during,
  outside,
  before,
  after,
  skip;

  String label(MealCategory meal) => switch (this) {
        during => 'Yes, I can eat during these hours',
        outside => 'I can’t eat during these hours',
        before => 'Eat before',
        after => 'Eat after',
        skip => 'Skip ${meal.name}',
      };
}

// Local civil-time windows. Overnight entries can overlap the following day.
const scheduleMealWindows = {
  MealCategory.breakfast: (7 * 60, 10 * 60),
  MealCategory.lunch: (11 * 60 + 30, 14 * 60),
  MealCategory.dinner: (17 * 60, 20 * 60),
};

String scheduleMealLabel(MealCategory meal) =>
    '${meal.name[0].toUpperCase()}${meal.name.substring(1)}';

DateTime scheduleDay(DateTime date, [int offset = 0]) =>
    DateTime(date.year, date.month, date.day + offset);

class ScheduleBlock {
  const ScheduleBlock({
    required this.id,
    required this.kind,
    required this.hours,
    this.repeat = ScheduleRepeat.once,
    this.weekdays = const {},
    this.endDate,
    this.label,
    this.mealTiming = const {},
  });

  factory ScheduleBlock.fromJson(String id, Map<String, dynamic> json) =>
      ScheduleBlock(
        id: id,
        kind: ScheduleKind.values.byName(json['kind'] as String? ?? 'work'),
        hours: WorkShift.fromJson(json),
        repeat:
            ScheduleRepeat.values.byName(json['repeat'] as String? ?? 'once'),
        weekdays: (json['weekdays'] as List?)?.cast<int>().toSet() ?? const {},
        endDate: planDate(json['endDate']),
        label: json['label'] as String?,
        mealTiming: {
          for (final meal in scheduleMealWindows.keys)
            if ((json['mealTiming'] as Map?)?[meal.name]
                case final String choice)
              meal: ScheduleMealTiming.values.byName(choice),
        },
      );

  final String id;
  final ScheduleKind kind;
  final WorkShift hours;
  final ScheduleRepeat repeat;
  final Set<int> weekdays;
  final DateTime? endDate;
  final String? label;
  final Map<MealCategory, ScheduleMealTiming> mealTiming;

  bool overlapsMeal(MealCategory meal) {
    final window = scheduleMealWindows[meal];
    if (window == null) return false;
    final (from, until) = window;
    final end = hours.end + (hours.overnight ? 1440 : 0);
    return (hours.start < until && end > from) ||
        (hours.overnight && end > 1440 + from);
  }

  ScheduleMealTiming? adjacentClassMealTiming(
    MealCategory meal,
    Iterable<ScheduleBlock> classes,
  ) {
    if (kind != ScheduleKind.school) return null;
    final (from, until) = scheduleMealWindows[meal]!;
    final choices = <ScheduleMealTiming>{};
    for (final other in classes) {
      final choice = other.mealTiming[meal];
      if (other.id == id ||
          other.kind != ScheduleKind.school ||
          choice == null ||
          other.hours.start >= until ||
          !_sharesScheduleDay(other)) {
        continue;
      }
      final (first, second) = hours.start <= other.hours.start
          ? (hours, other.hours)
          : (other.hours, hours);
      final firstEnd = first.end + (first.overnight ? 1440 : 0);
      if (firstEnd > from &&
          second.start > from &&
          second.start <= until &&
          second.start - firstEnd <= 15) {
        choices.add(choice);
      }
    }
    return choices.length == 1 ? choices.single : null;
  }

  bool _sharesScheduleDay(ScheduleBlock other) {
    final start =
        hours.date.isAfter(other.hours.date) ? hours.date : other.hours.date;
    for (var offset = 0; offset < 7; offset++) {
      final date = scheduleDay(start, offset);
      if (occurrenceOn(date) != null && other.occurrenceOn(date) != null) {
        return true;
      }
    }
    return false;
  }

  ScheduleBlock withMealTiming(Map<MealCategory, ScheduleMealTiming> timing) =>
      ScheduleBlock(
        id: id,
        kind: kind,
        hours: hours,
        repeat: repeat,
        weekdays: weekdays,
        endDate: endDate,
        label: label,
        mealTiming: {
          for (final entry in timing.entries)
            if (overlapsMeal(entry.key)) entry.key: entry.value,
        },
      );

  Map<String, String> mealTimingJson() =>
      mealTiming.map((meal, choice) => MapEntry(meal.name, choice.name));

  DateTime? get lastDate => switch (repeat) {
        ScheduleRepeat.once => hours.date,
        ScheduleRepeat.thisWeek =>
          scheduleDay(hours.date, DateTime.sunday - hours.date.weekday),
        ScheduleRepeat.twoWeeks => scheduleDay(hours.date, 13),
        ScheduleRepeat.weekly => endDate,
      };

  String? get timingError {
    if (hours.start == hours.end)
      return 'Choose different start and end times.';
    if (repeat == ScheduleRepeat.once) return null;
    if (weekdays.isEmpty) return 'Select at least one day.';
    final last = lastDate;
    for (var offset = 0; offset < 7; offset++) {
      final day = scheduleDay(hours.date, offset);
      if (last != null && day.isAfter(last)) break;
      if (weekdays.contains(day.weekday)) return null;
    }
    return 'Choose a date range that includes a selected day.';
  }

  WorkShift? occurrenceOn(DateTime date) {
    final day = scheduleDay(date);
    final last = lastDate;
    if (day.isBefore(hours.date) ||
        (last != null && day.isAfter(last)) ||
        (repeat != ScheduleRepeat.once && !weekdays.contains(day.weekday))) {
      return null;
    }
    return WorkShift(
      date: day,
      start: hours.start,
      end: hours.end,
      mealAccess: hours.mealAccess,
      breakStart: hours.breakStart,
      breakEnd: hours.breakEnd,
    );
  }

  Map<String, Object> toJson() => {
        ...hours.toJson(),
        'kind': kind.name,
        'repeat': repeat.name,
        if (repeat != ScheduleRepeat.once)
          'weekdays': weekdays.toList()..sort(),
        if (repeat == ScheduleRepeat.weekly && endDate != null)
          'endDate': calendarDate(endDate!),
        if (label != null) 'label': label!,
        if (mealTiming.isNotEmpty) 'mealTiming': mealTimingJson(),
      };
}
