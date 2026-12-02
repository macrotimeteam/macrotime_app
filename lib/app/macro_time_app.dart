import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
import 'package:macro_time/app/home_shell.dart';
import 'package:macro_time/core/theme/app_theme.dart';

class MacroTimeApp extends StatefulWidget {
  const MacroTimeApp({super.key, this.home = const HomeShell()});
  final Widget home;

  @override
  State<MacroTimeApp> createState() => _MacroTimeAppState();
}

class _MacroTimeAppState extends State<MacroTimeApp> {
  final _planning = ValueNotifier(false);

  @override
  void dispose() {
    _planning.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MealPlanningActivity(
      planning: _planning,
      child: MaterialApp(
        title: 'MacroTime',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        home: widget.home,
      ),
    );
  }
}
