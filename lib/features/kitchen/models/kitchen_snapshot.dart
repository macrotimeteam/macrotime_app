import 'package:macro_time/features/kitchen/models/kitchen_item.dart';

/// Read-only domain contract; consumers need no Kitchen widgets or storage.
class KitchenSnapshot {
  KitchenSnapshot(Iterable<KitchenItem> items,
      {Iterable<String> receipts = const []})
      : items = List.unmodifiable(items),
        _receipts = Set.unmodifiable(receipts);

  final List<KitchenItem> items;
  final Set<String> _receipts;

  bool hasReceipt(String id) => _receipts.contains(id);

  List<KitchenItem> inArea(StorageArea area) =>
      List.unmodifiable(items.where((item) => item.area == area));
}

abstract interface class KitchenSnapshotProvider {
  Future<KitchenSnapshot> readSnapshot();
  Stream<KitchenSnapshot> get snapshots;
}
