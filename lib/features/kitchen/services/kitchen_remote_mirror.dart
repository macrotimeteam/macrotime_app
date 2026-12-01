import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';

/// Keeps a remote copy of the Kitchen for server-side features.
///
/// The device copy stays the source of truth. A mirror never reads remote
/// data back into the Kitchen.
abstract interface class KitchenRemoteMirror {
  /// Replaces the remote Kitchen with [items]. Returns false (without
  /// throwing) when it could not run, e.g. signed out or offline.
  Future<bool> replaceAll(List<KitchenItem> items);
}

/// Fields written to `users/{uid}/kitchen/{itemId}`.
///
/// Matches what the AI Coach and grocery planner functions read: `name`,
/// `quantity` (display text), `displayUnit`, and `count` or `weightGrams`.
/// Weight is only given when the user entered a weight (kg/oz/lb convert
/// exactly to grams); a count or volume never becomes an invented weight.
Map<String, Object?> kitchenRemoteFields(KitchenItem item) {
  final grams = item.unit.dimension == UnitDimension.mass
      ? item.unit.convert(item.quantity, KitchenUnit.grams)
      : null;
  final milliliters = item.unit.dimension == UnitDimension.volume
      ? item.unit.convert(item.quantity, KitchenUnit.milliliters)
      : null;
  return {
    'name': item.name,
    'quantity': item.quantityLabel,
    'displayUnit': item.unit.label,
    'amount': item.quantity,
    'unit': item.unit.name,
    'count': item.unit == KitchenUnit.count ? item.quantity : null,
    'weightGrams': grams,
    'volumeMilliliters': milliliters,
    'area': item.area.name,
    'foodRecordId': item.foodRecordId,
    'brand': item.brand,
    'foodType': item.foodType,
    'preparationState': item.preparationState,
  };
}

/// Mirrors into the signed-in user's private Kitchen collection, which the
/// Firestore rules already restrict to that user.
class FirestoreKitchenMirror implements KitchenRemoteMirror {
  FirestoreKitchenMirror({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : _firestore = firestore,
        _auth = auth;

  final FirebaseFirestore? _firestore;
  final FirebaseAuth? _auth;

  /// Firestore batches allow 500 writes; stay well under.
  static const _batchSize = 400;

  @override
  Future<bool> replaceAll(List<KitchenItem> items) async {
    try {
      // Firebase is set up by the shared app code; never start it from here.
      if (_firestore == null && Firebase.apps.isEmpty) return false;
      final user = (_auth ?? FirebaseAuth.instance).currentUser;
      if (user == null) return false;
      final collection = (_firestore ?? FirebaseFirestore.instance)
          .collection('users')
          .doc(user.uid)
          .collection('kitchen');
      final existing = await collection.get();
      final keep = {for (final item in items) item.id};
      final writes = <void Function(WriteBatch)>[
        for (final item in items)
          (batch) => batch.set(collection.doc(item.id), {
                ...kitchenRemoteFields(item),
                'updatedAt': FieldValue.serverTimestamp(),
              }),
        for (final doc in existing.docs)
          if (!keep.contains(doc.id)) (batch) => batch.delete(doc.reference),
      ];
      final db = _firestore ?? FirebaseFirestore.instance;
      for (var start = 0; start < writes.length; start += _batchSize) {
        final batch = db.batch();
        for (final write in writes.skip(start).take(_batchSize)) {
          write(batch);
        }
        await batch.commit();
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}
