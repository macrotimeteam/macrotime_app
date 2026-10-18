import 'package:macro_time/features/kitchen/models/kitchen_item.dart';

/// Read-only domain contract; consumers need no Kitchen widgets or storage.
class KitchenSnapshot {
  KitchenSnapshot(Iterable<KitchenItem> items)
      : items = List.unmodifiable(items);

  final List<KitchenItem> items;

  List<KitchenItem> inArea(StorageArea area) =>
      List.unmodifiable(items.where((item) => item.area == area));
}

abstract interface class KitchenSnapshotProvider {
  Future<KitchenSnapshot> readSnapshot();
  Stream<KitchenSnapshot> get snapshots;
}
