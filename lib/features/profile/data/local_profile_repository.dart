import 'dart:convert';

import 'package:macro_time/core/firebase/account_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_food_profile.dart';
import '../models/kitchen_equipment_preferences.dart';
import '../models/nutrition_goals.dart';
import '../models/nutrition_goal_assessment.dart';
import 'profile_repository.dart';

class LocalProfileRepository implements ProfileRepository {
  LocalProfileRepository({
    this.openAccountStore,
    this.syncCoachFoodPreferences,
  });

  final AccountStore Function(String key)? openAccountStore;
  final Future<void> Function()? syncCoachFoodPreferences;
  static const localUserId = 'demo_user';

  String profileKey(String userId) {
    return 'macrotime_profile_$userId';
  }

  String goalsKey(String userId) {
    return 'macrotime_goals_$userId';
  }

  Future<String?> _read(String key) async {
    final store = openAccountStore?.call(key);
    return store == null
        ? (await SharedPreferences.getInstance()).getString(key)
        : store.read();
  }

  Future<void> _write(String key, Map<String, dynamic> data) async {
    final store = openAccountStore?.call(key);
    if (store != null) {
      await store.read();
      await store.writeMap(data);
    } else if (!await (await SharedPreferences.getInstance())
        .setString(key, jsonEncode(data))) {
      throw StateError('Could not save profile data.');
    }
  }

  @override
  Future<UserFoodProfile?> getFoodProfile(String userId) async =>
      _decodeFoodProfile(await _read(profileKey(userId)));

  UserFoodProfile? _decodeFoodProfile(String? saved) {
    if (saved == null || saved.isEmpty) {
      return null;
    }

    final Map<String, dynamic> data =
        Map<String, dynamic>.from(jsonDecode(saved));

    return UserFoodProfile.fromMap(data);
  }

  Future<
      ({
        UserFoodProfile? profile,
        Future<void> Function(UserFoodProfile) save,
      })> openFoodProfileEditor(String userId) async {
    final store = openAccountStore?.call(profileKey(userId));
    if (store == null) {
      return (
        profile: await getFoodProfile(userId),
        save: (profile) => saveFoodProfile(userId, profile),
      );
    }
    await syncCoachFoodPreferences?.call();
    return (
      profile: _decodeFoodProfile(await store.read()),
      // Keep the loaded revision so an open editor cannot overwrite a Coach
      // update made after it loaded.
      save: (profile) => store.writeMap(profile.toMap()),
    );
  }

  @override
  Future<void> saveFoodProfile(
    String userId,
    UserFoodProfile profile,
  ) async {
    await _write(profileKey(userId), profile.toMap());
  }

  Future<KitchenEquipmentPreferences?> getKitchenEquipment(
      String userId) async {
    final saved = await _read('macrotime_kitchen_equipment_$userId');
    return saved == null
        ? null
        : KitchenEquipmentPreferences.fromMap(
            jsonDecode(saved) as Map<String, dynamic>);
  }

  Future<void> saveKitchenEquipment(
      String userId, KitchenEquipmentPreferences equipment) async {
    await _write('macrotime_kitchen_equipment_$userId', equipment.toMap());
  }

  Future<Map<String, dynamic>?> _goalDocument(String userId) async {
    final saved = await _read(goalsKey(userId));
    if (saved == null || saved.isEmpty) return null;
    return jsonDecode(saved) as Map<String, dynamic>;
  }

  @override
  Future<NutritionGoals?> getNutritionGoals(String userId) async {
    final data = await _goalDocument(userId);
    return data == null ? null : NutritionGoals.fromMap(data);
  }

  Future<NutritionGoals?> getConfirmedNutritionGoals(String userId) async {
    final data = await _goalDocument(userId);
    return data != null && data['assessment'] is Map<String, dynamic>
        ? NutritionGoals.fromMap(data)
        : null;
  }

  Future<NutritionGoalAssessment?> getGoalAssessment(String userId) async {
    final root = await _goalDocument(userId);
    final assessment = root?['assessment'];
    if (assessment is! Map<String, dynamic>) return null;
    return NutritionGoalAssessment.fromMap(assessment);
  }

  Future<void> saveGoalAssessment(
    String userId,
    NutritionGoalAssessment assessment,
  ) =>
      _writeGoals(userId, {
        ...assessment.calculate().toMap(),
        'assessment': assessment.toMap(),
      });

  @override
  Future<void> saveNutritionGoals(
    String userId,
    NutritionGoals goals,
  ) =>
      _writeGoals(userId, goals.toMap());

  Future<void> _writeGoals(String userId, Map<String, dynamic> data) =>
      _write(goalsKey(userId), data);
}
