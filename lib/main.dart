import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:macro_time/app/macro_time_app.dart';
import 'package:macro_time/core/theme/app_fonts.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppFonts.registerLicense();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  runApp(const MacroTimeApp());
}
