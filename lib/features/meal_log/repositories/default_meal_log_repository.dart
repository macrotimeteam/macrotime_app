import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/default_repository_native.dart'
    if (dart.library.js_interop) 'package:macro_time/features/meal_log/repositories/default_repository_web.dart'
    as platform;

// Compile only the selected adapter; web has no native storage imports.
/// Selects persistent native storage or the browser's in-memory preview.
Future<MealLogRepository> createDefaultMealLogRepository() =>
    platform.createRepository();

/// Whether the default store clears when the browser page is refreshed.
bool get isMealLogPreview => platform.isPreview;
