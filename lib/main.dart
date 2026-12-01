import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:macro_time/app/account_app.dart';
import 'package:macro_time/app/macro_time_app.dart';
import 'package:macro_time/core/theme/app_fonts.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppFonts.registerLicense();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  final hasMobileFirebase = !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  runApp(hasMobileFirebase ? const AccountApp() : const MacroTimeApp());
}
