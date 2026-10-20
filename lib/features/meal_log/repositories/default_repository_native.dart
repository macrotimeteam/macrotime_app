import 'dart:io';

import 'package:macro_time/features/meal_log/repositories/file_meal_log_storage.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';
import 'package:path_provider/path_provider.dart';

const isPreview = false;

/// Opens this installation's meal file inside Application Support.
/// Tests can supply an isolated directory; lookup failures never use memory.
Future<MealLogRepository> createRepository({
  Future<Directory> Function()? resolveDirectory,
}) async {
  final Directory directory;
  try {
    directory = await (resolveDirectory ?? getApplicationSupportDirectory)();
    if (!directory.isAbsolute) throw const FileSystemException();
  } catch (_) {
    // Never expose paths or substitute a nonpersistent store on lookup failure.
    throw const MealLogStorageException(
        'Could not locate saved meal storage. Please retry.');
  }
  // Resolve the sandbox directory each launch; its absolute path can change.
  final file = File.fromUri(directory.uri.resolve('meal_log/meals.json'));
  return MealLogRepository(FileMealLogStorage(file));
}
