import 'package:flutter/material.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/services/meal_entry_id.dart';
import 'package:macro_time/features/meal_log/services/nutrition_calculator.dart';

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
  const MealEntryForm(
      {super.key,
      required this.date,
      required this.category,
      required this.onSave,
      this.entry});
  final DateTime date;
  final MealCategory category;
  final MealEntry? entry;
  final Future<void> Function(MealEntry) onSave;
  @override
  State<MealEntryForm> createState() => _MealEntryFormState();
}

class _MealEntryFormState extends State<MealEntryForm> {
  final _form = GlobalKey<FormState>();
  late final List<TextEditingController> _fields;
  late final String _id;
  late MealCategory _category;
  bool _saving = false;
  String? _error;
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
        createMealEntryId(); // Keep the same ID for edits and save retries.
    _category = entry?.category ?? widget.category;
    final n = entry?.nutritionPerServing;
    _fields = [
      entry?.foodName ?? '',
      entry?.servingLabel ?? '',
      '${entry?.servings ?? 1}',
      n?.calories.toString() ?? '',
      n?.protein.toString() ?? '',
      n?.carbs.toString() ?? '',
      n?.fat.toString() ?? ''
    ].map((text) => TextEditingController(text: text)).toList();
  }

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  // Validate before saving; keep entered values available if storage fails.
  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    }); // Prevent repeated submissions.
    try {
      final entry = MealEntry(
          id: _id,
          date: widget.entry?.date ?? widget.date,
          category: _category,
          foodName: _fields[0].text.trim(),
          servingLabel: _fields[1].text.trim(),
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
                    for (var i = 0; i < _fields.length; i++)
                      Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: TextFormField(
                              key: ValueKey('meal-field-$i'),
                              controller: _fields[i],
                              enabled: !_saving,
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
