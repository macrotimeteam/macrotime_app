import 'dart:io';

import 'package:macro_time/features/meal_log/repositories/file_meal_log_storage.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';
import 'package:path_provider/path_provider.dart';

Future<MealLogStorage> openCoachChatStorage() async {
  final directory = await getApplicationSupportDirectory();
  return FileMealLogStorage(
      File.fromUri(directory.uri.resolve('coach/chats.json')));
}
