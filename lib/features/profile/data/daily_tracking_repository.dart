import 'dart:convert';

import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/profile/models/daily_tracking.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DailyTrackingRepository {
  DailyTrackingRepository._();

  static final instance = DailyTrackingRepository._();
  static const _weightsKey = 'macrotime_daily_weights';
  static const _shiftsKey = 'macrotime_work_shifts';

  Future<Map<DateTime, double>> loadWeights() async {
    final weights = await _read(_weightsKey);
    final dates = weights.keys.toList()..sort((a, b) => b.compareTo(a));
    return {
      for (final day in dates) planDate(day)!: (weights[day] as num).toDouble(),
    };
  }

  Future<void> saveWeight(DateTime day, double kilograms) =>
      _update(_weightsKey, (weights) => weights[calendarDate(day)] = kilograms);

  Future<List<WorkShift>> loadShifts() async {
    final shifts = await _read(_shiftsKey);
    final keys = shifts.keys.toList()..sort();
    return [for (final key in keys) WorkShift.fromJson(shifts[key])];
  }

  Future<void> saveShift(WorkShift shift, {String? previousKey}) =>
      _update(_shiftsKey, (shifts) {
        if (shift.key != previousKey && shifts.containsKey(shift.key)) {
          throw const FormatException('A shift already starts at that time.');
        }
        shifts.remove(previousKey);
        shifts[shift.key] = shift.toJson();
      });

  Future<void> deleteShift(String key) =>
      _update(_shiftsKey, (shifts) => shifts.remove(key));

  Future<Map<String, dynamic>> _read(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return _decode(prefs.getString(key));
  }

  Map<String, dynamic> _decode(String? json) =>
      json == null ? {} : jsonDecode(json) as Map<String, dynamic>;

  Future<void>? _pending;

  Future<void> _update(
      String key, void Function(Map<String, dynamic>) change) async {
    final previous = _pending;
    final write = () async {
      if (previous != null) await previous;
      final prefs = await SharedPreferences.getInstance();
      final values = _decode(prefs.getString(key));
      change(values);
      if (!await prefs.setString(key, jsonEncode(values))) {
        await prefs.reload();
        throw StateError('Could not save tracking data');
      }
    }();
    final pending = write.then<void>((_) {}, onError: (Object _) {});
    _pending = pending;
    try {
      await write;
    } finally {
      if (identical(_pending, pending)) _pending = null;
    }
  }
}
