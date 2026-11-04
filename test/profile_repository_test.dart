import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/profile/data/in_memory_profile_repository.dart';
import 'package:macro_time/features/profile/models/user_food_profile.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';

void main() {
  test('food profile can be saved and loaded', () async {
    InMemoryProfileRepository repository = InMemoryProfileRepository();

    UserFoodProfile profile = UserFoodProfile(
      allergiesEstablished: true,
      allergies: ['Peanuts'],
      likes: ['Chicken', 'Rice'],
    );

    await repository.saveFoodProfile('user1', profile);

    UserFoodProfile? result = await repository.getFoodProfile('user1');

    expect(result?.allergies, ['Peanuts']);
    expect(result?.likes, ['Chicken', 'Rice']);
    expect(result?.allergiesEstablished, true);
  });

  test('nutrition goals can be saved and loaded', () async {
    InMemoryProfileRepository repository = InMemoryProfileRepository();

    NutritionGoals goals = NutritionGoals(
      calories: 2200,
      protein: 180,
      carbs: 230,
      fat: 65,
    );

    await repository.saveNutritionGoals('user1', goals);

    NutritionGoals? result = await repository.getNutritionGoals('user1');

    expect(result?.calories, 2200);
    expect(result?.protein, 180);
    expect(result?.carbs, 230);
    expect(result?.fat, 65);
  });

  test('missing user information returns null', () async {
    InMemoryProfileRepository repository = InMemoryProfileRepository();

    UserFoodProfile? profile = await repository.getFoodProfile('unknown');
    NutritionGoals? goals = await repository.getNutritionGoals('unknown');

    expect(profile, null);
    expect(goals, null);
  });

  test('users have separate profiles', () async {
    InMemoryProfileRepository repository = InMemoryProfileRepository();

    UserFoodProfile firstUser = UserFoodProfile(likes: ['Chicken']);

    UserFoodProfile secondUser = UserFoodProfile(likes: ['Salmon']);

    await repository.saveFoodProfile('user1', firstUser);
    await repository.saveFoodProfile('user2', secondUser);

    UserFoodProfile? result1 = await repository.getFoodProfile('user1');
    UserFoodProfile? result2 = await repository.getFoodProfile('user2');

    expect(result1?.likes, ['Chicken']);
    expect(result2?.likes, ['Salmon']);
  });

  test('saving again updates nutrition goals', () async {
    InMemoryProfileRepository repository = InMemoryProfileRepository();

    NutritionGoals firstGoals = NutritionGoals(calories: 2000, protein: 150);

    NutritionGoals newGoals = NutritionGoals(calories: 2400, protein: 190);

    await repository.saveNutritionGoals('user1', firstGoals);
    await repository.saveNutritionGoals('user1', newGoals);

    NutritionGoals? result = await repository.getNutritionGoals('user1');

    expect(result?.calories, 2400);
    expect(result?.protein, 190);
  });

  test('saving again updates food preferences', () async {
    InMemoryProfileRepository repository = InMemoryProfileRepository();

    await repository.saveFoodProfile('user1', UserFoodProfile(likes: ['Rice']));

    await repository.saveFoodProfile(
      'user1',
      UserFoodProfile(likes: ['Salmon']),
    );

    UserFoodProfile? result = await repository.getFoodProfile('user1');

    expect(result?.likes, ['Salmon']);
  });
}
