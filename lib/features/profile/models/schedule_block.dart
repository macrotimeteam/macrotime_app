import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/profile/models/daily_tracking.dart';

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
      );

  final String id;
  final ScheduleKind kind;
  final WorkShift hours;
  final ScheduleRepeat repeat;
  final Set<int> weekdays;
  final DateTime? endDate;
  final String? label;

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
      };
}
