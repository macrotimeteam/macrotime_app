import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_food_profile.dart';
import '../models/kitchen_equipment_preferences.dart';
import '../models/nutrition_goals.dart';
import '../models/nutrition_goal_assessment.dart';
import 'profile_repository.dart';

class LocalProfileRepository implements ProfileRepository {
  static const localUserId = 'demo_user';

  String profileKey(String userId) {
    return 'macrotime_profile_$userId';
  }

  String goalsKey(String userId) {
    return 'macrotime_goals_$userId';
  }

  @override
  Future<UserFoodProfile?> getFoodProfile(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(profileKey(userId));

    if (saved == null || saved.isEmpty) {
      return null;
    }

    final Map<String, dynamic> data =
        Map<String, dynamic>.from(jsonDecode(saved));

    return UserFoodProfile.fromMap(data);
  }

  @override
  Future<void> saveFoodProfile(
    String userId,
    UserFoodProfile profile,
  ) async {
    final prefs = await SharedPreferences.getInstance();

    final saved = await prefs.setString(
      profileKey(userId),
      jsonEncode(profile.toMap()),
    );

    if (!saved) {
      throw Exception('Could not save food profile');
    }
  }

  Future<KitchenEquipmentPreferences?> getKitchenEquipment(
      String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('macrotime_kitchen_equipment_$userId');
    return saved == null
        ? null
        : KitchenEquipmentPreferences.fromMap(
            jsonDecode(saved) as Map<String, dynamic>);
  }

  Future<void> saveKitchenEquipment(
      String userId, KitchenEquipmentPreferences equipment) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(
        'macrotime_kitchen_equipment_$userId', jsonEncode(equipment.toMap()))) {
      throw StateError('Could not save cooking equipment');
    }
  }

  Future<Map<String, dynamic>?> _goalDocument(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(goalsKey(userId));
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

  Future<void> _writeGoals(String userId, Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(goalsKey(userId), jsonEncode(data));

    if (!saved) {
      throw Exception('Could not save nutrition goals');
    }
  }
}
