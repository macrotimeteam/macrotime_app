import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/presentation/food_capture_screen.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/profile/presentation/barcode_scanner_screen.dart';
import 'package:macro_time/features/profile/data/in_memory_food_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/profile/presentation/food_form_screen.dart';
import 'package:macro_time/features/profile/data/food_repository.dart';

class FoodSearchScreen extends StatefulWidget {
  final FoodRepository? repository;
  const FoodSearchScreen({super.key, this.repository, this.onLogFood});

  final Future<bool?> Function(FoodLogSelection?)? onLogFood;

  @override
  State<FoodSearchScreen> createState() => _FoodSearchScreenState();
}

class _FoodSearchScreenState extends State<FoodSearchScreen> {
  late final FoodRepository repository;
  final TextEditingController searchController = TextEditingController();

  List<FoodRecord> results = [];
  bool loading = true;
  bool failed = false;
  bool openingEntry = false;
  int _request = 0;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    repository = widget.repository ?? InMemoryFoodRepository();
    _initializeFoods();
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

    if (mounted) await searchFoods();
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

  void _searchChanged(String value) {
    _request++;
    _debounce?.cancel();
    setState(() => loading = true);
    _debounce = Timer(const Duration(milliseconds: 180), searchFoods);
  }

  Future<void> _log(FoodLogSelection? selection) async {
    if (openingEntry) return;
    setState(() => openingEntry = true);
    FocusScope.of(context).unfocus();
    final saved = await widget.onLogFood!(selection);
    if (!mounted) return;
    if (saved == true) {
      Navigator.pop(context, true);
    } else {
      setState(() => openingEntry = false);
    }
  }

  Future<void> _scanBarcode() async {
    final barcode = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerScreen()),
    );
    if (mounted && barcode != null) await _openPhoto(barcode: barcode);
  }

  Future<void> _openPhoto({String? barcode}) async {
    final selection = await Navigator.of(context).push<FoodLogSelection>(
      MaterialPageRoute(builder: (_) => FoodCaptureScreen(barcode: barcode)),
    );
    if (mounted && selection != null) await _log(selection);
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
    if (widget.onLogFood != null) return _buildPicker(context);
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

  Widget _buildPicker(BuildContext context) {
    final theme = Theme.of(context);
    final canScan = kIsWeb ||
        const {TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.macOS}
            .contains(defaultTargetPlatform);
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(
        title: const Text('Add food'),
        backgroundColor: AppColors.ivory,
        actions: [
          PopupMenuButton<bool>(
            tooltip: 'Other ways to add food',
            enabled: !openingEntry,
            onSelected: (_) => _log(null),
            itemBuilder: (_) => const [
              PopupMenuItem(value: true, child: Text('Enter manually')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: searchController,
                onChanged: _searchChanged,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'Search foods',
                  hintText: 'Food name or brand',
                  prefixIcon:
                      const Icon(Icons.search_rounded, color: AppColors.pine),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18)),
                ),
              ),
              if (canScan)
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: openingEntry ? null : _scanBarcode,
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: const Text('Scan barcode'),
                    ),
                    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS)
                      TextButton.icon(
                        onPressed: openingEntry ? null : () => _openPhoto(),
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: const Text('Meal photo'),
                      ),
                  ],
                ),
              const SizedBox(height: 12),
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
                            ? const Center(child: Text('No foods found'))
                            : ListView.separated(
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                itemCount: results.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 6),
                                itemBuilder: (context, index) {
                                  final food = results[index];
                                  return Card(
                                    color: Colors.white,
                                    margin: EdgeInsets.zero,
                                    child: ListTile(
                                      enabled: !openingEntry,
                                      onTap: () => _log(FoodLogSelection(food)),
                                      leading: const Icon(
                                          Icons.restaurant_rounded,
                                          color: AppColors.sage),
                                      title: Text(food.name,
                                          style: theme.textTheme.titleMedium),
                                      subtitle: Text([
                                        if (food.brand != null) food.brand!,
                                        '${food.servingSize} ${food.servingUnit}',
                                        if (food.calories != null)
                                          '${food.calories!.round()} kcal',
                                        if (food.protein != null)
                                          '${food.protein!.toStringAsFixed(1)}P',
                                        if (food.fat != null)
                                          '${food.fat!.toStringAsFixed(1)}F',
                                        if (food.carbs != null)
                                          '${food.carbs!.toStringAsFixed(1)}C',
                                      ].join(' · ')),
                                      trailing: const Icon(
                                          Icons.add_circle_outline_rounded,
                                          color: AppColors.pine),
                                    ),
                                  );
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
    _debounce?.cancel();
    searchController.dispose();
    super.dispose();
  }
}
