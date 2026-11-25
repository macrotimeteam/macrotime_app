import 'package:flutter/material.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/services/meal_entry_id.dart';
import 'package:macro_time/features/meal_log/services/nutrition_calculator.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/meal_log/models/serving_unit.dart'; /// Provides the serving units available in the Meal Log.

/// Converts the stored category enum into its user-facing label.
String categoryLabel(MealCategory category) => switch (category) {
      MealCategory.breakfast => 'Breakfast',
      MealCategory.lunch => 'Lunch',
      MealCategory.dinner => 'Dinner',
      MealCategory.snack => 'Snack',
    };

/// Collects a manual meal entry or edits one, using nutrition for one serving.
/// The caller's save callback owns persistence; the form only collects values.
class MealEntryForm extends StatefulWidget {
  const MealEntryForm({
    super.key,
    required this.date,
    required this.category,
    required this.onSave,
    this.onDelete,
    this.entry,
    this.hour,
    this.food,
    this.suggestedServingLabel,
    this.reviewNote,
  });
  final DateTime date;
  final int? hour;
  final FoodRecord? food;
  final String? suggestedServingLabel;
  final String? reviewNote;
  final MealCategory category;
  final MealEntry? entry;
  final Future<void> Function(MealEntry) onSave;
  final Future<void> Function(MealEntry)? onDelete;
  @override
  State<MealEntryForm> createState() => _MealEntryFormState();
}

class _MealEntryFormState extends State<MealEntryForm> {
  final _form = GlobalKey<FormState>();
  late final List<TextEditingController> _fields;
  late final String _id;
  late MealCategory _category;
  /// Stores the serving unit selected by the user.
  /// Existing meals without a unit keep their original serving label.
  ServingUnit? _servingUnit;
  bool _saving = false;
  String? _error;
  /// Calculates the nutrition preview using the current form values.
  /// Returns null if any numeric field is empty or invalid.
  NutritionValues? get _previewNutrition {
  final servings = double.tryParse(_fields[2].text);

  /// Only calculate totals for a valid positive serving amount.
  if (servings == null || !servings.isFinite || servings <= 0) {
    return null;
  }

  final values = <double>[];

  // Read calories, protein, carbs, and fat per serving.
  for (var i = 3; i <= 6; i++) {
    final value = double.tryParse(_fields[i].text);

    if (value == null || !value.isFinite || value < 0) {
      return null;
    }

    values.add(value);
  }

  /// Multiply each nutrient by the number of servings.
  final totals = values.map((value) => value * servings).toList();

  // Avoid displaying invalid totals from extremely large numbers.
  if (totals.any((value) => !value.isFinite)) {
    return null;
  }

  return NutritionValues(
    calories: totals[0],
    protein: totals[1],
    carbs: totals[2],
    fat: totals[3],
  );
}
  static const _labels = [
    'Food name',
    'Serving label',
    'Servings',
    'Calories per serving (kcal)',
    'Protein per serving (g)',
    'Carbs per serving (g)',
    'Fat per serving (g)'
  ];
  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    _id = entry?.id ??
        createMealEntryId(); /// Keep the same ID for edits and save retries.
    _category = entry?.category ?? widget.category;
    _servingUnit = entry?.servingUnit; /// Use the saved unit when editing an existing meal.
    final n = entry?.nutritionPerServing;
    final food = widget.food;
    _fields = [
      entry?.foodName ?? food?.name ?? '',
      entry?.servingLabel ??
          widget.suggestedServingLabel ??
          (food == null ? '' : '${food.servingSize} ${food.servingUnit}'),
      '${entry?.servings ?? 1}',
      (n?.calories ?? food?.calories)?.toString() ?? '',
      (n?.protein ?? food?.protein)?.toString() ?? '',
      (n?.carbs ?? food?.carbs)?.toString() ?? '',
      (n?.fat ?? food?.fat)?.toString() ?? ''
    ].map((text) => TextEditingController(text: text)).toList();
  }

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  /// Validate before saving; keep entered values available if storage fails.
 Future<void> _save() async {
  final servings = double.tryParse(_fields[2].text);
  // When editing a meal, zero servings means the user wants to delete it.
  if (widget.entry != null && servings == 0 && widget.onDelete != null) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete meal?'),
        content: Text(
          'You entered 0 servings. Delete ${widget.entry!.foodName}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.onDelete!(widget.entry!);

      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not delete this meal. Please retry.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
    return;
  }

  if (!_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    }); /// Prevent repeated submissions.
    try {
      final entry = MealEntry(
          id: _id,
          date: widget.entry?.date ?? widget.date,
          category: _category,
          hour: widget.hour ?? widget.entry?.hour,
          foodName: _fields[0].text.trim(),
          servingLabel: _fields[1].text.trim(),
          servingUnit: _servingUnit,/// Save the selected unit with the meal.
          /// Older meals can still have no serving unit.
          servings: double.parse(_fields[2].text),
          nutritionPerServing: NutritionValues(
              calories: double.parse(_fields[3].text),
              protein: double.parse(_fields[4].text),
              carbs: double.parse(_fields[5].text),
              fat: double.parse(_fields[6].text)));
      const NutritionCalculator()
          .forEntry(entry); // Validate scaled nutrition too.
      await widget.onSave(
          entry); // Keep the form open until disk/storage confirms success.
      if (mounted) Navigator.of(context).pop(true);
    } on ArgumentError {
      if (mounted) {
        setState(() {
          _error =
              'Nutrition values are too large. Check servings and nutrients.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not save this meal. Check values and retry.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !_saving,
      child: Scaffold(
          appBar: AppBar(
              title: Text(widget.entry == null ? 'Add meal' : 'Edit meal'),
              automaticallyImplyLeading: !_saving),
          body: SafeArea(
              child: Form(
                  key: _form,
                  child: ListView(padding: const EdgeInsets.all(16), children: [
                    if (widget.reviewNote case final note?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(note),
                      ),
                    const Text(
                        'Enter nutrition for one serving. Totals multiply these values by servings.'),
                    DropdownButtonFormField<MealCategory>(
                        initialValue: _category,
                        isExpanded: true,
                        decoration:
                            const InputDecoration(labelText: 'Meal category'),
                        items: [
                          for (final category in MealCategory.values)
                            DropdownMenuItem(
                                value: category,
                                child: Text(categoryLabel(category)))
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => setState(() {
                                  _category = value!;
                                })),

                    /// Let users choose the unit for their food portion.
                    /// A null value keeps the original serving label.
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: DropdownButtonFormField<ServingUnit>(
                        initialValue: _servingUnit,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Serving unit (optional)',
                        ),
                        hint: const Text('Use serving label'),
                        items: [
                          // Show each supported unit in the dropdown.
                          for (final unit in ServingUnit.values)
                            DropdownMenuItem(
                              value: unit,
                              child: Text(unit.label),
                            ),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) {
                                setState(() {
                                  _servingUnit = value;
                                });
                              },
                      ),
                    ),
                    for (var i = 0; i < _fields.length; i++)
                      Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: TextFormField(
                              key: ValueKey('meal-field-$i'),
                              controller: _fields[i],

                              /// Refresh the nutrition preview when servings or nutrients change.
                              onChanged: (value) {
                              if (i >= 2) {
                                 setState(() {});
                                }
                              },
                              enabled : !_saving,
                              decoration:
                                  InputDecoration(labelText: _labels[i]),
                              keyboardType: i < 2
                                  ? TextInputType.text
                                  : const TextInputType.numberWithOptions(
                                      decimal: true),
                              validator: (text) {
                                if (i < 2) {
                                  return (text ?? '').trim().isEmpty
                                      ? 'Required'
                                      : null;
                                }
                                final value = double.tryParse(text ?? '');
                                if (value == null ||
                                    !value.isFinite ||
                                    (i == 2 ? value <= 0 : value < 0)) {
                                  return i == 2
                                      ? 'Enter a positive number'
                                      : 'Enter zero or a positive number';
                                }
                                return null;
                              })),
                              /// Show updated nutrition totals as the user changes portions.
if (_previewNutrition != null)
  Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Nutrition preview'),
            Text(
              'Calories: ${_previewNutrition!.calories.toStringAsFixed(1)} kcal',
            ),
            Text(
              'Protein: ${_previewNutrition!.protein.toStringAsFixed(1)} g',
            ),
            Text(
              'Carbs: ${_previewNutrition!.carbs.toStringAsFixed(1)} g',
            ),
            Text(
              'Fat: ${_previewNutrition!.fat.toStringAsFixed(1)} g',
            ),
          ],
        ),
      ),
    ),
  ),
                    if (_error != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Text(_error!)),
                    const SizedBox(height: 24),
                    FilledButton(
                        onPressed: _saving ? null : _save,
                        child: Text(_saving ? 'Saving…' : 'Save meal')),
                  ])))));
}
