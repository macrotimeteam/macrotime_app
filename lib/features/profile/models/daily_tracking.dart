import 'package:macro_time/features/ai_coach/models/plan_validation.dart';

enum WorkMealAccess {
  anytime('Yes'),
  breakOnly('Only on a break'),
  none('No');

  const WorkMealAccess(this.label);
  final String label;
}

class WorkShift {
  const WorkShift({
    required this.date,
    required this.start,
    required this.end,
    required this.mealAccess,
    this.breakStart,
    this.breakEnd,
  });

  factory WorkShift.fromJson(Map<String, dynamic> data) => WorkShift(
        date: planDate(data['date'])!,
        start: data['start'] as int,
        end: data['end'] as int,
        mealAccess: WorkMealAccess.values.byName(data['mealAccess'] as String),
        breakStart: data['breakStart'] as int?,
        breakEnd: data['breakEnd'] as int?,
      );

  final DateTime date;
  final int start;
  final int end;
  final WorkMealAccess mealAccess;
  final int? breakStart;
  final int? breakEnd;

  String get key => '${calendarDate(date)}T${mealClock(start)}';
  bool get overnight => end < start;
  DateTime get endDate =>
      DateTime(date.year, date.month, date.day + (overnight ? 1 : 0));

  bool get hasValidBreak {
    final startOfBreak = breakStart;
    final endOfBreak = breakEnd;
    if (startOfBreak == null || endOfBreak == null) return false;
    int shiftMinute(int minute) =>
        overnight && minute < start ? minute + 1440 : minute;
    final from = shiftMinute(startOfBreak);
    final to = shiftMinute(endOfBreak);
    return from >= start && to > from && to <= shiftMinute(end);
  }

  Map<String, Object> toJson() => {
        'date': calendarDate(date),
        'start': start,
        'end': end,
        'mealAccess': mealAccess.name,
        if (mealAccess == WorkMealAccess.breakOnly) ...{
          'breakStart': breakStart!,
          'breakEnd': breakEnd!,
        },
      };

  Map<String, Object> toCoachJson() => {
        ...toJson(),
        'start': mealClock(start),
        'end': mealClock(end),
        if (mealAccess == WorkMealAccess.breakOnly) ...{
          'breakStart': mealClock(breakStart!),
          'breakEnd': mealClock(breakEnd!),
        },
      };
}

String mealClock(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
