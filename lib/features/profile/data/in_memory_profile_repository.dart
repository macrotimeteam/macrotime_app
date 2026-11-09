import '../models/user_food_profile.dart';
import '../models/nutrition_goals.dart';
import 'profile_repository.dart';

class InMemoryProfileRepository implements ProfileRepository {
  final Map<String, UserFoodProfile> foodProfiles = {};
  final Map<String, NutritionGoals> nutritionGoals = {};

  @override
  Future<UserFoodProfile?> getFoodProfile(String userId) async {
    return foodProfiles[userId];
  }

  @override
  Future<void> saveFoodProfile(String userId, UserFoodProfile profile) async {
    foodProfiles[userId] = profile;
  }

  @override
  Future<NutritionGoals?> getNutritionGoals(String userId) async {
    return nutritionGoals[userId];
  }

  @override
  Future<void> saveNutritionGoals(String userId, NutritionGoals goals) async {
    nutritionGoals[userId] = goals;
  }
}
