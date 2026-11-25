import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_food_profile.dart';
import '../models/nutrition_goals.dart';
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

  @override
  Future<NutritionGoals?> getNutritionGoals(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(goalsKey(userId));

    if (saved == null || saved.isEmpty) {
      return null;
    }

    final Map<String, dynamic> data =
        Map<String, dynamic>.from(jsonDecode(saved));

    return NutritionGoals.fromMap(data);
  }

  @override
  Future<void> saveNutritionGoals(
    String userId,
    NutritionGoals goals,
  ) async {
    final prefs = await SharedPreferences.getInstance();

    final saved = await prefs.setString(
      goalsKey(userId),
      jsonEncode(goals.toMap()),
    );

    if (!saved) {
      throw Exception('Could not save nutrition goals');
    }
  }
}
