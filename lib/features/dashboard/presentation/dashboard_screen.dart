import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/feature_placeholder.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePlaceholder(
      title: 'Dashboard',
      message: 'Dashboard coming soon',
      icon: Icons.dashboard_outlined,
    );
  }
}
