import 'package:flutter/material.dart';
import 'package:macro_time/app/home_shell.dart';
import 'package:macro_time/core/theme/app_theme.dart';

class MacroTimeApp extends StatelessWidget {
  const MacroTimeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MacroTime',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: const HomeShell(),
    );
  }
}
