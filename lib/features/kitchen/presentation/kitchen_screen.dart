import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/feature_placeholder.dart';

class KitchenScreen extends StatelessWidget {
  const KitchenScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePlaceholder(
      title: 'Kitchen',
      message: 'Kitchen & Grocery coming soon',
      icon: Icons.kitchen_outlined,
    );
  }
}
