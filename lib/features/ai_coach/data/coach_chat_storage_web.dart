import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<MealLogStorage> openCoachChatStorage() async =>
    _BrowserCoachChatStorage(await SharedPreferences.getInstance());

class _BrowserCoachChatStorage implements MealLogStorage {
  _BrowserCoachChatStorage(this.preferences);
  final SharedPreferences preferences;
  @override
  String get key => 'macrotime_coach_chats_v1';

  @override
  Future<String?> read() async => preferences.getString(key);

  @override
  Future<void> write(String snapshot) async {
    if (!await preferences.setString(key, snapshot)) {
      throw StateError('Could not save chat history');
    }
  }
}
