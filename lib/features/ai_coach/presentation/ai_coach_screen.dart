import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/feature_placeholder.dart';

class AiCoachScreen extends StatelessWidget {
  const AiCoachScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const FeaturePlaceholder(
      title: 'AI Coach',
      message: 'AI Coach coming soon',
      icon: Icons.auto_awesome_outlined,
    );
  }
}
