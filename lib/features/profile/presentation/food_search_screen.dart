import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/presentation/food_picker.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/profile/data/in_memory_food_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/profile/presentation/food_form_screen.dart';
import 'package:macro_time/features/profile/data/food_repository.dart';

class FoodSearchScreen extends StatefulWidget {
  final FoodRepository? repository;
  const FoodSearchScreen(
      {super.key,
      this.repository,
      this.onLogFood,
      this.onSaveDirect,
      this.hour,
      this.calories,
      this.calorieGoal,
      this.startInQuickAdd = false,
      this.destinationControl,
      this.onLogMultiple});

  final Future<bool?> Function(FoodLogSelection?)? onLogFood;
  final Future<void> Function(FoodLogSelection)? onSaveDirect;
  final int? hour;
  final double? calories;
  final double? calorieGoal;
  final bool startInQuickAdd;
  final Widget? destinationControl;
  final Future<bool?> Function()? onLogMultiple;

  @override
  State<FoodSearchScreen> createState() => _FoodSearchScreenState();
}

class _FoodSearchScreenState extends State<FoodSearchScreen> {
  late final FoodRepository repository;
  final TextEditingController searchController = TextEditingController();

  List<FoodRecord> results = [];
  bool loading = true;
  bool failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    repository = widget.repository ?? InMemoryFoodRepository();
    if (widget.onLogFood == null) _initializeFoods();
  }

  Future<void> _initializeFoods() async {
    try {
      await loadFoods();
    } catch (_) {
      if (mounted)
        setState(() {
          failed = true;
          loading = false;
        });
    }
  }

  Future<void> loadFoods() async {
    if (await repository.getFoodById('chicken1') == null) {
      await repository.saveFood(
        FoodRecord(
          id: 'chicken1',
          name: 'Chicken Breast',
          type: 'generic',
          servingSize: 100,
          servingUnit: 'g',
          calories: 165,
          protein: 31,
          carbs: 0,
          fat: 3.6,
          preparationState: 'cooked',
        ),
      );
    }

    if (await repository.getFoodById('salmon1') == null) {
      await repository.saveFood(
        FoodRecord(
          id: 'salmon1',
          name: 'Salmon',
          type: 'generic',
          servingSize: 100,
          servingUnit: 'g',
          calories: 208,
          protein: 20.4,
          carbs: 0,
          fat: 13.4,
          preparationState: 'cooked',
        ),
      );
    }

    if (await repository.getFoodById('rice1') == null) {
      await repository.saveFood(
        FoodRecord(
          id: 'rice1',
          name: 'White Rice',
          type: 'generic',
          servingSize: 100,
          servingUnit: 'g',
          calories: 130,
          protein: 2.7,
          carbs: 28,
          fat: 0.3,
          preparationState: 'cooked',
        ),
      );
    }

    if (mounted && widget.onLogFood == null) await searchFoods();
  }

  Future<void> searchFoods() async {
    final request = ++_request;
    try {
      final foods = await repository.searchFoods(searchController.text);
      if (!mounted || request != _request) return;
      setState(() {
        results = foods;
        loading = false;
        failed = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        failed = true;
        loading = false;
      });
    }
  }

  Future<void> openFoodForm({FoodRecord? food}) async {
    bool? saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => FoodFormScreen(
          repository: repository,
          food: food,
        ),
      ),
    );

    if (saved == true) {
      await searchFoods();
    }
  }

  Widget foodCard(FoodRecord food) {
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: () {
          openFoodForm(food: food);
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                food.name,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${food.servingSize} ${food.servingUnit} • ${food.type}',
              ),
              if (food.brand != null) Text('Brand: ${food.brand}'),
              const SizedBox(height: 8),
              Text(
                'Calories: ${food.calories?.toString() ?? 'Unknown'}',
              ),
              Text(
                'Protein: ${food.protein?.toString() ?? 'Unknown'} g',
              ),
              Text(
                'Carbs: ${food.carbs?.toString() ?? 'Unknown'} g',
              ),
              Text(
                'Fat: ${food.fat?.toString() ?? 'Unknown'} g',
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final onLog = widget.onLogFood;
    if (onLog != null) {
      return FoodPicker(
        repository: repository,
        loadSavedFoods: loadFoods,
        onLog: onLog,
        onSaveDirect: widget.onSaveDirect,
        hour: widget.hour,
        calories: widget.calories,
        calorieGoal: widget.calorieGoal,
        startInQuickAdd: widget.startInQuickAdd,
        destinationControl: widget.destinationControl,
        onLogMultiple: widget.onLogMultiple,
      );
    }
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(
        title: const Text('Food Search'),
        backgroundColor: AppColors.ivory,
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          openFoodForm();
        },
        backgroundColor: AppColors.pine,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Add Food'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              TextField(
                controller: searchController,
                onChanged: (value) {
                  searchFoods();
                },
                decoration: const InputDecoration(
                  labelText: 'Search Foods',
                  hintText: 'Chicken, Salmon, Rice...',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                  filled: true,
                  fillColor: Colors.white,
                ),
              ),
              const SizedBox(height: 20),
              Expanded(
                child: loading
                    ? const Center(child: CircularProgressIndicator())
                    : failed
                        ? Center(
                            child: TextButton(
                                onPressed: searchFoods,
                                child:
                                    const Text('Could not load foods. Retry')))
                        : results.isEmpty
                            ? const Center(
                                child: Text('No foods found'),
                              )
                            : ListView.builder(
                                itemCount: results.length,
                                itemBuilder: (context, index) {
                                  return foodCard(results[index]);
                                },
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }
}
