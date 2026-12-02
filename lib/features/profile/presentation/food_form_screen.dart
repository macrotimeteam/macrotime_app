import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/profile/data/food_repository.dart';
import 'package:macro_time/features/profile/data/open_food_facts_converter.dart';
import 'package:macro_time/features/profile/data/open_food_facts_service.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/profile/presentation/barcode_scanner_screen.dart';

class FoodFormScreen extends StatefulWidget {
  final FoodRepository repository;
  final FoodRecord? food;

  const FoodFormScreen({
    super.key,
    required this.repository,
    this.food,
  });

  @override
  State<FoodFormScreen> createState() => _FoodFormScreenState();
}

class _FoodFormScreenState extends State<FoodFormScreen> {
  final TextEditingController nameController = TextEditingController();
  final TextEditingController brandController = TextEditingController();
  final TextEditingController barcodeController = TextEditingController();
  final TextEditingController servingController = TextEditingController();
  final TextEditingController servingsController = TextEditingController();
  final TextEditingController caloriesController = TextEditingController();
  final TextEditingController proteinController = TextEditingController();
  final TextEditingController carbsController = TextEditingController();
  final TextEditingController fatController = TextEditingController();
  final TextEditingController ingredientsController = TextEditingController();
  final TextEditingController allergensController = TextEditingController();

  final OpenFoodFactsService foodService = OpenFoodFactsService();
  final OpenFoodFactsConverter foodConverter = OpenFoodFactsConverter();

  final List<String> servingUnits = [
    'g',
    'kg',
    'oz',
    'lb',
    'mL',
    'L',
    'cup',
    'tbsp',
    'tsp',
    'fl oz',
    'serving',
    'piece',
    'item',
    'scoop',
    'slice',
    'container',
  ];

  String foodType = 'generic';
  String servingUnit = 'g';
  String preparationState = 'none';
  String foodSource = 'manual';
  String verificationStatus = 'unverified';

  bool saving = false;
  bool searchingBarcode = false;

  @override
  void initState() {
    super.initState();

    if (widget.food != null) {
      fillFoodFields(widget.food!);
    } else {
      servingController.text = '100';
      servingsController.text = '1';
    }
  }

  void fillFoodFields(FoodRecord food) {
    nameController.text = food.name;
    brandController.text = food.brand ?? '';
    barcodeController.text = food.barcode ?? '';
    servingController.text = food.servingSize.toString();
    servingsController.text = food.servingsPerContainer.toString();

    caloriesController.text = food.calories?.toString() ?? '';
    proteinController.text = food.protein?.toString() ?? '';
    carbsController.text = food.carbs?.toString() ?? '';
    fatController.text = food.fat?.toString() ?? '';

    ingredientsController.text = food.ingredients.join(', ');
    allergensController.text = food.allergens.join(', ');

    foodType = food.type;
    servingUnit = food.servingUnit;
    preparationState = food.preparationState ?? 'none';
    foodSource = food.source;
    verificationStatus = food.verificationStatus;

    if (!servingUnits.contains(servingUnit)) {
      servingUnits.add(servingUnit);
    }
  }

  Widget inputField(
    String label,
    TextEditingController controller, {
    bool number = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        keyboardType: number
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          filled: true,
          fillColor: Colors.white,
        ),
      ),
    );
  }

  Widget servingUnitField() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DropdownButtonFormField<String>(
        key: ValueKey(servingUnit),
        initialValue: servingUnit,
        decoration: const InputDecoration(
          labelText: 'Serving Unit',
          border: OutlineInputBorder(),
          filled: true,
          fillColor: Colors.white,
        ),
        items: servingUnits.map((unit) {
          return DropdownMenuItem<String>(
            value: unit,
            child: Text(unit),
          );
        }).toList(),
        onChanged: (value) {
          if (value != null) {
            setState(() {
              servingUnit = value;
            });
          }
        },
      ),
    );
  }

  Widget barcodeField() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: barcodeController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Barcode (optional)',
                border: OutlineInputBorder(),
                filled: true,
                fillColor: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Scan Barcode',
            icon: const Icon(Icons.camera_alt_outlined),
            onPressed:
                searchingBarcode || MealPlanningActivity.isPlanning(context)
                    ? null
                    : openBarcodeScanner,
          ),
          IconButton(
            tooltip: 'Search Barcode',
            icon: const Icon(Icons.search),
            onPressed:
                searchingBarcode || MealPlanningActivity.isPlanning(context)
                    ? null
                    : lookupBarcode,
          ),
        ],
      ),
    );
  }

  Future<void> openBarcodeScanner() async {
    if (MealPlanningActivity.isPlanning(context, listen: false)) return;
    String? barcode = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (context) => const BarcodeScannerScreen(),
      ),
    );

    if (!mounted) return;

    if (barcode != null && barcode.isNotEmpty) {
      barcodeController.text = barcode;
      await lookupBarcode();
    }
  }

  Future<void> lookupBarcode() async {
    if (MealPlanningActivity.isPlanning(context, listen: false)) return;
    String barcode = barcodeController.text.trim();

    if (barcode.isEmpty || !RegExp(r'^[0-9]+$').hasMatch(barcode)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid barcode first')),
      );
      return;
    }

    setState(() {
      searchingBarcode = true;
    });

    try {
      FoodRecord? existingFood =
          await widget.repository.getFoodByBarcode(barcode);

      if (!mounted) return;

      if (existingFood != null) {
        if (widget.food?.id == existingFood.id) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('You are already editing this food')),
          );
          return;
        }

        bool? saved = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (context) => FoodFormScreen(
              repository: widget.repository,
              food: existingFood,
            ),
          ),
        );

        if (!mounted) return;

        if (saved == true) {
          Navigator.pop(context, true);
        }

        return;
      }

      Map<String, dynamic>? product = await foodService.getProduct(barcode);

      if (!mounted) return;

      if (product == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Product not found. You can enter its information manually.',
            ),
          ),
        );
        return;
      }

      product['code'] = barcode;

      FoodRecord? food = foodConverter.convertProduct(product);

      if (food == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Product information is incomplete. Enter it manually.',
            ),
          ),
        );
        return;
      }

      setState(() {
        fillFoodFields(food);
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Product found! Review the information before saving.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Barcode lookup failed: $error')),
      );
    } finally {
      if (mounted) {
        setState(() {
          searchingBarcode = false;
        });
      }
    }
  }

  List<String> makeList(String text) {
    List<String> results = [];

    for (String item in text.split(',')) {
      String value = item.trim();

      if (value.isNotEmpty) {
        results.add(value);
      }
    }

    return results;
  }

  double? readNumber(TextEditingController controller) {
    if (controller.text.trim().isEmpty) {
      return null;
    }

    return double.tryParse(controller.text.trim());
  }

  Future<void> saveFood() async {
    String name = nameController.text.trim();

    double? serving = readNumber(servingController);
    double? servings = readNumber(servingsController);
    double? calories = readNumber(caloriesController);
    double? protein = readNumber(proteinController);
    double? carbs = readNumber(carbsController);
    double? fat = readNumber(fatController);

    if (name.isEmpty || serving == null || servings == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a food name and valid serving details'),
        ),
      );
      return;
    }

    List<TextEditingController> nutritionFields = [
      caloriesController,
      proteinController,
      carbsController,
      fatController,
    ];

    List<double?> nutritionValues = [
      calories,
      protein,
      carbs,
      fat,
    ];

    for (int i = 0; i < nutritionFields.length; i++) {
      if (nutritionFields[i].text.trim().isNotEmpty &&
          nutritionValues[i] == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter valid nutrition numbers')),
        );
        return;
      }
    }

    setState(() {
      saving = true;
    });

    try {
      FoodRecord food = FoodRecord(
        id: widget.food?.id ?? 'food_${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        type: foodType,
        brand: brandController.text.trim().isEmpty
            ? null
            : brandController.text.trim(),
        barcode: barcodeController.text.trim().isEmpty
            ? null
            : barcodeController.text.trim(),
        servingSize: serving,
        servingUnit: servingUnit,
        servingsPerContainer: servings,
        calories: calories,
        protein: protein,
        carbs: carbs,
        fat: fat,
        ingredients: makeList(ingredientsController.text),
        allergens: makeList(allergensController.text),
        preparationState: preparationState == 'none' ? null : preparationState,
        source: foodSource,
        verificationStatus: verificationStatus,
        skinOn: widget.food?.skinOn,
        boneIn: widget.food?.boneIn,
      );

      await widget.repository.saveFood(food);

      if (!mounted) return;

      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save food: $error')),
      );
    } finally {
      if (mounted) {
        setState(() {
          saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(
        title: Text(widget.food == null ? 'Add Food' : 'Edit Food'),
        backgroundColor: AppColors.ivory,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              inputField('Food Name', nameController),
              DropdownButtonFormField<String>(
                key: ValueKey(foodType),
                initialValue: foodType,
                decoration: const InputDecoration(
                  labelText: 'Food Type',
                  border: OutlineInputBorder(),
                  filled: true,
                  fillColor: Colors.white,
                ),
                items: ['generic', 'packaged', 'restaurant'].map((type) {
                  return DropdownMenuItem<String>(
                    value: type,
                    child: Text(type),
                  );
                }).toList(),
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      foodType = value;
                    });
                  }
                },
              ),
              const SizedBox(height: 12),
              inputField('Brand (optional)', brandController),
              barcodeField(),
              if (searchingBarcode) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 12),
                const Text('Looking up product...'),
                const SizedBox(height: 12),
              ],
              inputField('Serving Size', servingController, number: true),
              servingUnitField(),
              inputField(
                'Servings Per Container',
                servingsController,
                number: true,
              ),
              const SizedBox(height: 12),
              const Text(
                'Nutrition Information',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              inputField('Calories', caloriesController, number: true),
              inputField('Protein (g)', proteinController, number: true),
              inputField('Carbs (g)', carbsController, number: true),
              inputField('Fat (g)', fatController, number: true),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey(preparationState),
                initialValue: preparationState,
                decoration: const InputDecoration(
                  labelText: 'Preparation',
                  border: OutlineInputBorder(),
                  filled: true,
                  fillColor: Colors.white,
                ),
                items: ['none', 'raw', 'cooked'].map((state) {
                  return DropdownMenuItem<String>(
                    value: state,
                    child: Text(state),
                  );
                }).toList(),
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      preparationState = value;
                    });
                  }
                },
              ),
              const SizedBox(height: 12),
              inputField(
                'Ingredients (separate with commas)',
                ingredientsController,
              ),
              inputField(
                'Allergens (separate with commas)',
                allergensController,
              ),
              const SizedBox(height: 12),
              if (foodSource == 'open_food_facts')
                const Text(
                  'Imported from Open Food Facts. Check the label, '
                  'serving size, and nutrition values before saving. '
                  'Liquid products may need manual unit corrections.',
                  style: TextStyle(fontSize: 12),
                ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: saving || searchingBarcode ? null : saveFood,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.pine,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  child: Text(saving ? 'Saving...' : 'Save Food'),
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
    nameController.dispose();
    brandController.dispose();
    barcodeController.dispose();
    servingController.dispose();
    servingsController.dispose();
    caloriesController.dispose();
    proteinController.dispose();
    carbsController.dispose();
    fatController.dispose();
    ingredientsController.dispose();
    allergensController.dispose();
    super.dispose();
  }
}
