/// Storage implementations must preserve the previous snapshot if a write
/// fails. A missing store returns null; unreadable data must throw instead.
abstract interface class MealLogStorage {
  /// Equal keys identify the same store for serialization within one isolate.
  String get key;

  Future<String?> read();
  Future<void> write(String snapshot);
}

/// A recoverable storage failure. Messages never include meal data or paths.
class MealLogStorageException implements Exception {
  const MealLogStorageException(this.message);

  final String message;

  @override
  String toString() => 'MealLogStorageException: $message';
}
