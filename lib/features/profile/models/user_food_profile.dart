class UserFoodProfile {
  final bool allergiesEstablished;
  final List<String> allergies;
  final bool dietaryPreferencesEstablished;
  final List<String> dietaryPreferences;
  final List<String> likes;
  final List<String> dislikes;

  UserFoodProfile({
    this.allergiesEstablished = false,
    List<String> allergies = const [],
    this.dietaryPreferencesEstablished = false,
    List<String> dietaryPreferences = const [],
    List<String> likes = const [],
    List<String> dislikes = const [],
  })  : allergies = cleanList(allergies),
        dietaryPreferences = cleanList(dietaryPreferences),
        likes = cleanList(likes),
        dislikes = cleanList(dislikes);

  static List<String> cleanList(List<String> items) {
    List<String> cleaned = [];

    for (String item in items) {
      String food = item.trim().replaceAll(RegExp(r'\s+'), ' ');

      if (food.isEmpty) {
        continue;
      }

      bool duplicate = false;

      for (String savedFood in cleaned) {
        if (savedFood.toLowerCase() == food.toLowerCase()) {
          duplicate = true;
          break;
        }
      }

      if (!duplicate) {
        cleaned.add(food);
      }
    }

    return cleaned;
  }

  Map<String, dynamic> toMap() {
    return {
      'allergiesEstablished': allergiesEstablished,
      'allergies': allergies,
      'dietaryPreferencesEstablished': dietaryPreferencesEstablished,
      'dietaryPreferences': dietaryPreferences,
      'likes': likes,
      'dislikes': dislikes,
    };
  }

  factory UserFoodProfile.fromMap(Map<String, dynamic> map) {
    List<String> getList(String key) {
      if (map[key] is List) {
        List<String> items = [];

        for (var item in map[key]) {
          if (item is String) {
            items.add(item);
          }
        }

        return items;
      }

      return [];
    }

    return UserFoodProfile(
      allergiesEstablished: map['allergiesEstablished'] == true,
      allergies: getList('allergies'),
      dietaryPreferencesEstablished:
          map['dietaryPreferencesEstablished'] == true,
      dietaryPreferences: getList('dietaryPreferences'),
      likes: getList('likes'),
      dislikes: getList('dislikes'),
    );
  }
}
