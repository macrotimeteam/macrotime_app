import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/food_record.dart';
import 'food_repository.dart';

class FirestoreFoodRepository implements FoodRepository {
  final FirebaseFirestore firestore;
  final String userId;

  FirestoreFoodRepository({
    required this.firestore,
    required this.userId,
  }) {
    if (userId.trim().isEmpty) {
      throw ArgumentError('A user ID is required');
    }
  }

  CollectionReference<Map<String, dynamic>> get foods {
    return firestore
        .collection('users')
        .doc(userId)
        .collection('profile')
        .doc('saved_foods')
        .collection('items');
  }

  @override
  Future<List<FoodRecord>> searchFoods(String search) async {
    QuerySnapshot<Map<String, dynamic>> snapshot = await foods.get();

    List<FoodRecord> results = [];
    String text = search.trim().toLowerCase();

    for (var document in snapshot.docs) {
      FoodRecord food = FoodRecord.fromMap(document.data());

      String name = food.name.toLowerCase();
      String brand = (food.brand ?? '').toLowerCase();
      String barcode = food.barcode ?? '';

      if (name.contains(text) ||
          brand.contains(text) ||
          barcode.contains(text)) {
        results.add(food);
      }
    }

    return results;
  }

  @override
  Future<FoodRecord?> getFoodById(String id) async {
    DocumentSnapshot<Map<String, dynamic>> document = await foods.doc(id).get();

    if (!document.exists || document.data() == null) {
      return null;
    }

    return FoodRecord.fromMap(document.data()!);
  }

  @override
  Future<FoodRecord?> getFoodByBarcode(String barcode) async {
    QuerySnapshot<Map<String, dynamic>> snapshot =
        await foods.where('barcode', isEqualTo: barcode).limit(1).get();

    if (snapshot.docs.isEmpty) {
      return null;
    }

    return FoodRecord.fromMap(snapshot.docs.first.data());
  }

  @override
  Future<void> saveFood(FoodRecord food) async {
    if (food.barcode != null) {
      FoodRecord? existingFood = await getFoodByBarcode(food.barcode!);

      if (existingFood != null && existingFood.id != food.id) {
        throw ArgumentError(
          'Barcode already belongs to another food',
        );
      }
    }

    await foods.doc(food.id).set(food.toMap());
  }
}
