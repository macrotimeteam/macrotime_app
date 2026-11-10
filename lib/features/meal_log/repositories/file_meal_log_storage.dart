import 'dart:io';
import 'dart:math';

import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';

/// Native local JSON storage. The caller supplies a durable, app-private file.
/// No default path is chosen: temporary/current directories are not app storage.
class FileMealLogStorage implements MealLogStorage {
  FileMealLogStorage(File file) : _file = file.absolute;

  final File _file;

  @override
  String get key => _file.uri.normalizePath().toString();

  @override
  Future<String?> read() async {
    try {
      return await _file.readAsString();
    } on FileSystemException catch (error) {
      // Distinguish a missing file from permissions and other I/O failures.
      // A directory or dangling link at this path is not an empty store.
      try {
        final code = error.osError?.errorCode;
        if ((code == 2 || code == 3) &&
            await FileSystemEntity.type(_file.path, followLinks: false) ==
                FileSystemEntityType.notFound) {
          return null;
        }
      } on FileSystemException {
        // Fall through to the sanitized storage error.
      }
      throw const MealLogStorageException('Could not read saved meals.');
    } on FormatException {
      throw const MealLogStorageException('Saved meals are not valid UTF-8.');
    }
  }

  @override
  Future<void> write(String snapshot) async {
    final random = Random.secure();
    final suffix = List.generate(16, (_) => random.nextInt(256))
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    final temporary = File('${_file.path}.$suffix.tmp');
    try {
      await _file.parent.create(recursive: true);
      await temporary.writeAsString(snapshot, flush: true);
      // Same-directory rename replaces the old snapshot only after a complete
      // write. Never delete the saved file first, including on Windows.
      await temporary.rename(_file.path);
    } on FileSystemException {
      throw const MealLogStorageException(
          'Could not save meals. Please retry.');
    } finally {
      try {
        if (await temporary.exists()) await temporary.delete();
      } on FileSystemException {
        // Cleanup failure must not hide the original error or successful save.
      }
    }
  }
}
