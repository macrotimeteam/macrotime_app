import 'package:flutter/material.dart';

class MealPlanningActivity extends InheritedNotifier<ValueNotifier<bool>> {
  const MealPlanningActivity({
    super.key,
    required ValueNotifier<bool> planning,
    required super.child,
  }) : super(notifier: planning);

  static const scansPaused =
      'Scanning is paused while AI Coach works on your meal plan.';

  static bool isPlanning(BuildContext context, {bool listen = true}) {
    final activity = listen
        ? context.dependOnInheritedWidgetOfExactType<MealPlanningActivity>()
        : context.getInheritedWidgetOfExactType<MealPlanningActivity>();
    return activity?.notifier?.value ?? false;
  }

  static ValueNotifier<bool>? controller(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MealPlanningActivity>()?.notifier;
}
