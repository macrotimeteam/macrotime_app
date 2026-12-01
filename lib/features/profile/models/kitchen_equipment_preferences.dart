import 'package:macro_time/features/profile/models/user_food_profile.dart';

class KitchenEquipmentPreferences {
  KitchenEquipmentPreferences(
      {List<String> tools = const [], this.onlyAvailable = false})
      : tools = List.unmodifiable(UserFoodProfile.cleanList(tools));

  factory KitchenEquipmentPreferences.fromMap(Map<String, dynamic> map) {
    final raw = map['tools'];
    final onlyAvailable = map['onlyAvailable'];
    if (raw is! List ||
        raw.length > 40 ||
        raw.any((tool) =>
            tool is! String || tool.trim().isEmpty || tool.length > 80) ||
        onlyAvailable is! bool) {
      throw const FormatException('Invalid cooking equipment preferences');
    }
    return KitchenEquipmentPreferences(
      tools: raw.cast<String>(),
      onlyAvailable: onlyAvailable,
    );
  }

  final List<String> tools;
  final bool onlyAvailable;

  Map<String, Object> toMap() => {
        'tools': tools,
        'onlyAvailable': onlyAvailable,
      };
}
