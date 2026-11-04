
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/profile/models/user_food_profile.dart';

void main() {
  test('cleanList removes duplicates and extra spaces', () {
    List<String> foods = [
      ' Chicken ',
      'chicken',
      '  Greek   Yogurt ',
      '',
      'Salmon',
    ];

    List<String> result = UserFoodProfile.cleanList(foods);

    expect(result, ['Chicken', 'Greek Yogurt', 'Salmon']);
  });
  
  
  test('toMap saves food preferences correctly', () {
    UserFoodProfile profile = UserFoodProfile(
      allergiesEstablished: true,
      allergies: ['Peanuts'],
      dietaryPreferencesEstablished: true,
      dietaryPreferences: ['High Protein'],
      likes: ['Chicken'],
      dislikes: ['Mushrooms'],
    );

    Map<String, dynamic> result = profile.toMap();

    expect(result['allergiesEstablished'], true);
    expect(result['allergies'], ['Peanuts']);
    expect(result['dietaryPreferencesEstablished'], true);
    expect(result['dietaryPreferences'], ['High Protein']);
    expect(result['likes'], ['Chicken']);
    expect(result['dislikes'], ['Mushrooms']);
  });



  test('fromMap loads food preferences correctly', () {
    Map<String, dynamic> data = {
      'allergiesEstablished': true,
      'allergies': ['Peanuts', ' Milk '],
      'dietaryPreferencesEstablished': true,
      'dietaryPreferences': ['Vegetarian'],
      'likes': ['Chicken', 'chicken'],
      'dislikes': ['Mushrooms'],
    };

    UserFoodProfile profile = UserFoodProfile.fromMap(data);

    expect(profile.allergiesEstablished, true);
    expect(profile.allergies, ['Peanuts', 'Milk']);
    expect(profile.dietaryPreferencesEstablished, true);
    expect(profile.dietaryPreferences, ['Vegetarian']);
    expect(profile.likes, ['Chicken']);
    expect(profile.dislikes, ['Mushrooms']);
  });


}
