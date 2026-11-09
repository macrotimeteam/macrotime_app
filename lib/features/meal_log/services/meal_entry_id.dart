import 'dart:math';

/// Creates a random 128-bit ID once for a new meal.
/// Keep it during edits and save retries so identity never depends on list order.
String createMealEntryId() {
  final random =
      Random.secure(); // Secure randomness avoids timestamp collisions.
  return List.generate(16, (_) => random.nextInt(256))
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
}
