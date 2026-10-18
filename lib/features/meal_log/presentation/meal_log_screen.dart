import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/feature_placeholder.dart';

class MealLogScreen extends StatelessWidget {
  const MealLogScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePlaceholder(
      title: 'Meal Log',
      message: 'Meal Log coming soon',
      icon: Icons.restaurant_outlined,
    );
  }
}
