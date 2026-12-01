import 'dart:async';

import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';

/// Small Kitchen + Grocery summary for the Dashboard. Contains no widgets.
class KitchenSummary {
  KitchenSummary({
    required this.totalItems,
    required Map<StorageArea, int> itemsByArea,
    required List<String> runningLow,
    required this.groceryTotal,
    required this.groceryPurchased,
  })  : itemsByArea = Map.unmodifiable(itemsByArea),
        runningLow = List.unmodifiable(runningLow);

  factory KitchenSummary.from(
      KitchenSnapshot kitchen, GroceryListSnapshot grocery) {
    final low = kitchen.items.where((item) => item.isLowStock).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return KitchenSummary(
      totalItems: kitchen.items.length,
      itemsByArea: {
        for (final area in StorageArea.values)
          area: kitchen.inArea(area).length,
      },
      runningLow: low.map((item) => item.name).toList(),
      groceryTotal: grocery.total,
      groceryPurchased: grocery.purchasedCount,
    );
  }

  final int totalItems;
  final Map<StorageArea, int> itemsByArea;
  final List<String> runningLow;
  final int groceryTotal;
  final int groceryPurchased;

  int get groceryRemaining => groceryTotal - groceryPurchased;
  int get runningLowCount => runningLow.length;
  bool get isEmpty => totalItems == 0 && groceryTotal == 0;
  double get groceryProgress =>
      groceryTotal == 0 ? 0 : groceryPurchased / groceryTotal;
}

/// Combines Kitchen and Grocery into one summary stream for the Dashboard.
class KitchenSummaryService {
  KitchenSummaryService({
    required KitchenSnapshotProvider kitchen,
    required GroceryRepository grocery,
  })  : _kitchen = kitchen,
        _grocery = grocery;

  /// The app's shared Kitchen and grocery list, for the Dashboard.
  factory KitchenSummaryService.shared() => KitchenSummaryService(
      kitchen: KitchenRepository.shared, grocery: GroceryRepository.shared);

  final KitchenSnapshotProvider _kitchen;
  final GroceryRepository _grocery;

  Future<KitchenSummary> read() async => KitchenSummary.from(
      await _kitchen.readSnapshot(), await _grocery.readSnapshot());

  /// Emits a fresh summary initially and whenever either side changes.
  Stream<KitchenSummary> watch() {
    late final StreamController<KitchenSummary> controller;
    final subscriptions = <StreamSubscription<Object>>[];
    Future<void> emit() async {
      try {
        final summary = await read();
        if (!controller.isClosed) controller.add(summary);
      } catch (error, stack) {
        if (!controller.isClosed) controller.addError(error, stack);
      }
    }

    controller = StreamController<KitchenSummary>(
      onListen: () {
        subscriptions
          ..add(_kitchen.snapshots.listen((_) => emit()))
          ..add(_grocery.snapshots.listen((_) => emit()));
        emit();
      },
      onCancel: () async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      },
    );
    return controller.stream;
  }
}
