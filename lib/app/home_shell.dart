import 'package:flutter/material.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/dashboard/presentation/dashboard_screen.dart';
import 'package:macro_time/features/kitchen/presentation/kitchen_screen.dart';
import 'package:macro_time/features/meal_log/presentation/meal_log_screen.dart';
import 'package:macro_time/features/profile/presentation/profile_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          DashboardScreen(
            onOpenMealLog: () => setState(() => _selectedIndex = 2),
            onOpenCoach: () => setState(() => _selectedIndex = 1),
            onOpenKitchen: () => setState(() => _selectedIndex = 3),
          ),
          AiCoachScreen(active: _selectedIndex == 1),
          MealLogScreen(active: _selectedIndex == 2),
          const KitchenScreen(),
          const ProfileScreen(),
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
