import '../models/user_food_profile.dart';
import '../models/nutrition_goals.dart';

abstract class ProfileRepository {
  Future<UserFoodProfile?> getFoodProfile(String userId);

  Future<void> saveFoodProfile(String userId, UserFoodProfile profile);

  Future<NutritionGoals?> getNutritionGoals(String userId);

  Future<void> saveNutritionGoals(String userId, NutritionGoals goals);
}
