import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/profile/data/in_memory_food_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/profile/presentation/barcode_scanner_screen.dart';

class FoodFormScreen extends StatefulWidget {
  final InMemoryFoodRepository repository;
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
  bool saving = false;

  @override
  void initState() {
    super.initState();

    FoodRecord? food = widget.food;

    if (food != null) {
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

      if (!servingUnits.contains(servingUnit)) {
        servingUnits.add(servingUnit);
      }
    } else {
      servingController.text = '100';
      servingsController.text = '1';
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
      child: TextField(
        controller: barcodeController,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: 'Barcode (optional)',
          border: const OutlineInputBorder(),
          filled: true,
          fillColor: Colors.white,
          suffixIcon: IconButton(
            tooltip: 'Scan Barcode',
            icon: const Icon(Icons.camera_alt_outlined),
            onPressed: openBarcodeScanner,
          ),
        ),
      ),
    );
  }

  Future<void> openBarcodeScanner() async {
    String? barcode = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (context) => const BarcodeScannerScreen(),
      ),
    );

    if (!mounted || barcode == null || barcode.isEmpty) return;

    FoodRecord? existingFood =
        await widget.repository.getFoodByBarcode(barcode);

    if (!mounted) return;

    if (existingFood != null) {
      if (widget.food?.id == existingFood.id) {
        setState(() {
          barcodeController.text = barcode;
        });
        return;
      }

      await Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => FoodFormScreen(
            repository: widget.repository,
            food: existingFood,
          ),
        ),
      );
    } else {
      setState(() {
        barcodeController.text = barcode;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Food not found. You can add it now.'),
        ),
      );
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
          const SnackBar(
            content: Text('Enter valid nutrition numbers'),
          ),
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
        source: widget.food?.source ?? 'manual',
        verificationStatus: widget.food?.verificationStatus ?? 'unverified',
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
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: saving ? null : saveFood,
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
