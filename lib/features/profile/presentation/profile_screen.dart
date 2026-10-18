import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/feature_placeholder.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePlaceholder(
      title: 'Profile',
      message: 'Profile coming soon',
      icon: Icons.person_outline_rounded,
    );
  }
}
