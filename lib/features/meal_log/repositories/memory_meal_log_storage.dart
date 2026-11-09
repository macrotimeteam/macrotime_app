import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';

/// Browser preview storage; page refresh clears the snapshot.
class MemoryMealLogStorage implements MealLogStorage {
  String? _snapshot;
  @override
  String get key => 'memory-meal-log-${identityHashCode(this)}';
  @override
  Future<String?> read() async => _snapshot;
  @override
  Future<void> write(String snapshot) async {
    _snapshot = snapshot; // The repository still applies its normal JSON rules.
  }
}
