import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class KitchenStore {
  Future<String?> read();
  Future<void> write(String value);
}

/// Device-local checkpoint storage, independent of the shared Firebase project.
class PreferencesKitchenStore implements KitchenStore {
  final SharedPreferencesAsync _preferences = SharedPreferencesAsync();
  static const _key = 'macro_time.kitchen.inventory.v1';

  @override
  Future<String?> read() => _preferences.getString(_key);

  @override
  Future<void> write(String value) => _preferences.setString(_key, value);
}

class KitchenRepository implements KitchenSnapshotProvider {
  KitchenRepository(this._store);

  static final shared = KitchenRepository(PreferencesKitchenStore());
  final KitchenStore _store;
  final _changes = StreamController<KitchenSnapshot>.broadcast();
  // Create futures only when an operation starts. A constructor-time future
  // can belong to a different async/test clock from the screen that reads it.
  Future<void>? _queue;

  @override
  Stream<KitchenSnapshot> get snapshots => _changes.stream;

  Future<KitchenSnapshot> _read() async {
    final raw = await _store.read();
    if (raw == null) return KitchenSnapshot([]);
    final document = jsonDecode(raw) as Map<String, dynamic>;
    if (document['version'] != 1) {
      throw const FormatException('Unsupported Kitchen inventory version.');
    }
    final items = (document['items'] as List)
        .map((json) => KitchenItem.fromJson(json as Map<String, dynamic>))
        .toList();
    if (items.map((item) => item.id).toSet().length != items.length) {
      throw const FormatException('Duplicate Kitchen item IDs.');
    }
    return KitchenSnapshot(items);
  }

  @override
  Future<KitchenSnapshot> readSnapshot() async {
    final pending = _queue;
    if (pending != null) {
      await pending;
    }
    return _read();
  }

  /// Serializes read-modify-write operations so fast taps cannot lose updates.
  Future<void> _mutate(void Function(List<KitchenItem>) change) {
    final operation = (_queue ?? Future<void>.value()).then((_) async {
      final items = (await _read()).items.toList();
      change(items);
      await _store.write(jsonEncode({
        'version': 1,
        'items': items.map((item) => item.toJson()).toList(),
      }));
      _changes.add(KitchenSnapshot(items));
    });
    _queue =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  Future<void> add({
    required String name,
    required double quantity,
    required KitchenUnit unit,
    required StorageArea area,
    String? foodRecordId,
  }) {
    final random = Random.secure();
    final id = List.generate(
            16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
    final item = KitchenItem(
        id: id,
        name: name,
        quantity: quantity,
        unit: unit,
        area: area,
        foodRecordId: foodRecordId);
    return _mutate((items) => items.add(item));
  }

  Future<void> update(KitchenItem item) => _mutate((items) {
        final index = items.indexWhere((existing) => existing.id == item.id);
        if (index < 0) throw StateError('This item no longer exists.');
        items[index] = item;
      });

  Future<void> remove(String id) =>
      _mutate((items) => items.removeWhere((item) => item.id == id));

  Future<void> dispose() => _changes.close();
}
