import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/memory_meal_log_storage.dart';

const isPreview = true;
final _repository = MealLogRepository(MemoryMealLogStorage());
// Share preview meals across screen recreation within the same browser page.
/// Returns the page's shared preview repository, without durable storage.
Future<MealLogRepository> createRepository() async => _repository;
