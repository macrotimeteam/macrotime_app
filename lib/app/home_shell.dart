import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/app/account_data.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/services/background_coach_plans.dart';
import 'package:macro_time/features/ai_coach/services/firebase_coach_client.dart';
import 'package:macro_time/features/dashboard/presentation/dashboard_screen.dart';
import 'package:macro_time/features/kitchen/presentation/kitchen_screen.dart';
import 'package:macro_time/features/kitchen/services/kitchen_food_search.dart';
import 'package:macro_time/features/meal_log/presentation/meal_log_screen.dart';
import 'package:macro_time/features/profile/presentation/profile_screen.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, this.account, this.accountLabel, this.signOut});
  final AccountData? account;
  final String? accountLabel;
  final Future<void> Function()? signOut;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;
  ({DateTime date, int revision})? _savedPlanLocation;
  StreamSubscription<RemoteMessage>? _notificationTaps;

  @override
  void initState() {
    super.initState();
    if (FirebaseBackgroundCoachPlans.supportsNotifications) {
      unawaited(_listenForPlanNotifications());
    }
  }

  Future<void> _listenForPlanNotifications() async {
    try {
      await FirebaseCoachClient.initialize();
      if (!mounted) return;
      _notificationTaps =
          FirebaseMessaging.onMessageOpenedApp.listen(_openPlan);
      _openPlan(await FirebaseMessaging.instance.getInitialMessage());
    } catch (_) {
      // The AI Coach tab remains available if notifications aren't configured.
    }
  }

  void _openPlan(RemoteMessage? message) {
    if (mounted && FirebaseBackgroundCoachPlans.opensCoach(message)) {
      _openCoach();
    }
  }

  void _openCoach() => setState(() => _selectedIndex = 1);

  @override
  void dispose() {
    _notificationTaps?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final userId = account?.uid ?? LocalProfileRepository.localUserId;
    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          DashboardScreen(
            onOpenMealLog: () => setState(() => _selectedIndex = 2),
            onOpenCoach: _openCoach,
            onOpenKitchen: () => setState(() => _selectedIndex = 3),
          ),
          AiCoachScreen(
            mealLog: account?.coachMeals,
            chatRepository: account?.chats,
            active: _selectedIndex == 1,
            onOpenCoach: _openCoach,
            onPlanSaved: (date) => setState(() {
              _savedPlanLocation = (
                date: date,
                revision: (_savedPlanLocation?.revision ?? 0) + 1
              );
              _selectedIndex = 2;
            }),
          ),
          MealLogScreen(
              repository: account?.meals,
              profile: account?.profile,
              foods: account?.foods,
              userId: userId,
              active: _selectedIndex == 2,
              savedPlanLocation: _savedPlanLocation),
          KitchenScreen(
              repository: account?.kitchen,
              groceryRepository: account?.grocery,
              foodSearch: (query) =>
                  searchFoodDatabase(query, savedFoods: account?.foods)),
          ProfileScreen(
            profile: account?.profile,
            tracking: account?.tracking,
            userId: userId,
            accountLabel: widget.accountLabel,
            signOut: widget.signOut,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          setState(() => _selectedIndex = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard_rounded),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: 'AI Coach',
          ),
          NavigationDestination(
            icon: Icon(Icons.restaurant_outlined),
            selectedIcon: Icon(Icons.restaurant_rounded),
            label: 'Meal Log',
          ),
          NavigationDestination(
            icon: Icon(Icons.kitchen_outlined),
            selectedIcon: Icon(Icons.kitchen_rounded),
            label: 'Kitchen',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline_rounded),
            selectedIcon: Icon(Icons.person_rounded),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}
