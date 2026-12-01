import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';
import 'package:macro_time/features/profile/data/daily_tracking_repository.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';
import 'package:macro_time/features/profile/models/user_food_profile.dart';
import 'package:macro_time/features/profile/presentation/food_preferences_screen.dart';
import 'package:macro_time/features/profile/presentation/kitchen_equipment_screen.dart';
import 'package:macro_time/features/profile/presentation/goal_setup_screen.dart';
import 'package:macro_time/features/profile/presentation/nutrition_goals_card.dart';
import 'package:macro_time/features/profile/presentation/weight_log_screen.dart';
import 'package:macro_time/features/profile/presentation/schedules_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    this.profile,
    this.tracking,
    this.userId = LocalProfileRepository.localUserId,
    this.email,
    this.signOut,
  });
  final LocalProfileRepository? profile;
  final DailyTrackingRepository? tracking;
  final String userId;
  final String? email;
  final Future<void> Function()? signOut;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final _repository = widget.profile ?? LocalProfileRepository();
  String get _userId => widget.userId;
  late Future<NutritionGoals?> _goals =
      _repository.getConfirmedNutritionGoals(_userId);
  bool _opening = false;

  Future<void> _editGoals() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final previous = await _repository.getGoalAssessment(_userId);
      if (!mounted) return;
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => GoalSetupScreen(
          initial: previous,
          save: (assessment) =>
              _repository.saveGoalAssessment(_userId, assessment),
        ),
      ));
      if (saved == true && mounted) {
        setState(
            () => _goals = _repository.getConfirmedNutritionGoals(_userId));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nutrition goals updated.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Could not open saved answers. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _editPreferences() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final profile = await _repository.getFoodProfile(_userId);
      if (!mounted) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => FoodPreferencesScreen(
          profile: profile ?? UserFoodProfile(),
          save: (updated) => _repository.saveFoodProfile(_userId, updated),
        ),
      ));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Could not open food preferences. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Profile', style: AppFonts.sectionHeading),
                  if (widget.email case final email?) Text(email),
                  const SizedBox(height: 16),
                  FutureBuilder<NutritionGoals?>(
                    future: _goals,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Text('Loading nutrition goals…');
                      }
                      if (snapshot.hasError) {
                        return TextButton(
                          onPressed: () => setState(() => _goals =
                              _repository.getConfirmedNutritionGoals(_userId)),
                          child: const Text('Could not load goals. Retry'),
                        );
                      }
                      final goals = snapshot.data;
                      return NutritionGoalsCard(
                        goals: goals ?? NutritionGoals.starter,
                        caption: goals == null
                            ? 'Temporary targets until you set your own.'
                            : null,
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48)),
                    onPressed: _opening ? null : _editGoals,
                    icon: const Icon(Icons.tune),
                    label: const Text('Change goals'),
                  ),
                  const SizedBox(height: 24),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Column(children: [
                      ListTile(
                        leading: const Icon(Icons.monitor_weight_outlined,
                            color: AppColors.pine),
                        title: const Text('Weight Log'),
                        subtitle: const Text('Record your daily weight'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                                builder: (_) => WeightLogScreen(
                                    repository: widget.tracking))),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.calendar_month_outlined,
                            color: AppColors.pine),
                        title: const Text('Schedules'),
                        subtitle: const Text('Work, school, and meal breaks'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                                builder: (_) => SchedulesScreen(
                                    repository: widget.tracking))),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.restaurant_outlined,
                            color: AppColors.pine),
                        title: const Text('Food Preferences'),
                        subtitle: const Text(
                            'Allergies, dietary restrictions, likes, and dislikes'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _opening ? null : _editPreferences,
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.soup_kitchen_outlined,
                            color: AppColors.pine),
                        title: const Text('Cooking tools'),
                        subtitle: const Text('Equipment AI Coach can use'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                                builder: (_) => KitchenEquipmentScreen(
                                    profile: _repository, userId: _userId))),
                      ),
                    ]),
                  ),
                  if (widget.signOut case final signOut?) ...[
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: () async {
                        try {
                          await signOut();
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content:
                                      Text('Could not sign out. Try again.')),
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.logout),
                      label: const Text('Sign out'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
}
