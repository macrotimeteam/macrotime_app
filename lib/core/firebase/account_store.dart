import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';

/// A versioned account document for repositories that already use JSON
/// snapshots. The revision check prevents a stale device overwriting a save.
class AccountStore implements MealLogStorage, KitchenStore {
  AccountStore(this._document);

  final DocumentReference<Map<String, dynamic>> _document;
  String? _revision;
  static const _chunkSize = 160000; // Even four-byte characters fit in a doc.
  static const _maxChunks = 100; // Leave room to replace a snapshot atomically.

  @override
  String get key => _document.path;

  DocumentReference<Map<String, dynamic>> _chunk(int index) =>
      _document.collection('chunks').doc('$index');

  @override
  Future<String?> read() async {
    for (var retry = 0; retry < 3; retry++) {
      final header = (await _document.get()).data();
      if (header == null) {
        _revision = null;
        return null;
      }
      final revision = header['revision'] as String;
      final count = header['chunks'] as int;
      if (count < 1 || count > _maxChunks) {
        throw const FormatException('Invalid account snapshot');
      }
      final parts = await Future.wait(
        List.generate(
            count, (index) async => (await _chunk(index).get()).data()),
      );
      if (parts.every((part) => part?['revision'] == revision)) {
        _revision = revision;
        return parts.map((part) => part!['value'] as String).join();
      }
    }
    throw StateError('Account data changed while loading. Try again.');
  }

  @override
  Future<void> write(String value) async {
    final chunks = <String>[];
    for (var offset = 0; offset < value.length;) {
      var end = min(offset + _chunkSize, value.length);
      // Keep surrogate pairs together when splitting an encoded snapshot.
      if (end < value.length && value.codeUnitAt(end - 1) & 0xfc00 == 0xd800) {
        end--;
      }
      chunks.add(value.substring(offset, end));
      offset = end;
    }
    if (chunks.isEmpty || chunks.length > _maxChunks) {
      throw StateError('Account snapshot is too large.');
    }
    final expected = _revision;
    final next = newLocalId();
    await _document.firestore.runTransaction((transaction) async {
      final current = (await transaction.get(_document)).data();
      if (current?['revision'] != expected) {
        throw StateError('Account data changed on another device. Try again.');
      }
      final previousCount = current?['chunks'] as int? ?? 0;
      if (previousCount < 0 || previousCount > _maxChunks) {
        throw const FormatException('Invalid account snapshot');
      }
      for (final (index, part) in chunks.indexed) {
        transaction.set(_chunk(index), {'revision': next, 'value': part});
      }
      for (var index = chunks.length; index < previousCount; index++) {
        transaction.delete(_chunk(index));
      }
      transaction.set(_document, {'revision': next, 'chunks': chunks.length});
    });
    _revision = next;
  }

  Future<Map<String, dynamic>> readMap() async =>
      jsonDecode(await read() ?? '{}') as Map<String, dynamic>;

  Future<void> writeMap(Map<String, dynamic> value) => write(jsonEncode(value));
}
