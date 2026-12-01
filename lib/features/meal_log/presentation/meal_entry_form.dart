import 'dart:async';

import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/widgets/nutrition_facts_panel.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/presentation/meal_nutrition_summary_card.dart';
import 'package:macro_time/features/meal_log/services/meal_entry_id.dart';
import 'package:macro_time/features/meal_log/services/nutrition_calculator.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/meal_log/models/serving_unit.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';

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
    this.minute,
    this.food,
    this.suggestedServingLabel,
    this.reviewNote,
    this.goals,
  });
  final DateTime date;
  final int? hour;
  final int? minute;
  final FoodRecord? food;
  final String? suggestedServingLabel;
  final String? reviewNote;
  final NutritionGoals? goals;
  final MealCategory category;
  final MealEntry? entry;
  final Future<void> Function(MealEntry) onSave;
  final Future<void> Function(MealEntry)? onDelete;
  @override
  State<MealEntryForm> createState() => _MealEntryFormState();
}

class _MealEntryFormState extends State<MealEntryForm> {
  final _form = GlobalKey<FormState>();
  final _detailsHeader = GlobalKey();
  late final List<TextEditingController> _fields;
  late final String _id;
  late MealCategory _category;
  late bool _detailsOpen;
  late bool _editingDetails;
  ServingUnit? _servingUnit;
  String? _referenceFoodId;
  double? _servingGrams;
  Map<String, FoodServingMeasure> _servingMeasures = const {};
  final _servingAmounts = <ServingUnit, double>{};
  bool _saving = false;
  String? _error;

  /// Calculates the nutrition preview using the current form values.
  /// Returns null if any numeric field is empty or invalid.
  NutritionValues? get _previewNutrition {
    final servings = double.tryParse(_fields[2].text);

    if (servings == null || !servings.isFinite || servings <= 0) {
      return null;
    }

    final perServing = _nutritionPerServing;
    if (perServing.length != _nutrientKeys.length ||
        perServing.values.any((value) => !(value * servings).isFinite)) {
      return null;
    }

    return NutritionValues(
      calories: perServing['calories']! * servings,
      protein: perServing['protein']! * servings,
      carbs: perServing['carbs']! * servings,
      fat: perServing['fat']! * servings,
    );
  }

  static const _labels = [
    'Food name',
    'Serving label',
    'Servings',
    'Calories (kcal)',
    'Protein (g)',
    'Carbs (g)',
    'Fat (g)'
  ];

  static const _nutrientKeys = ['calories', 'protein', 'carbs', 'fat'];

  Map<String, double> get _nutritionPerServing {
    final values = <String, double>{};
    for (var i = 0; i < _nutrientKeys.length; i++) {
      final value = double.tryParse(_fields[i + 3].text);
      if (value != null && value.isFinite && value >= 0) {
        values[_nutrientKeys[i]] = value;
      }
    }
    return values;
  }

  String get _servingLabel {
    final amount = _fields[1].text.trim();
    final unit = _servingUnit;
    if (amount.isEmpty || unit == null) return amount;
    final suffix = switch ((unit, double.tryParse(amount) == 1)) {
      (ServingUnit.count, true) => 'item',
      (ServingUnit.cups, true) => 'cup',
      _ => unit.abbreviation,
    };
    return '$amount $suffix';
  }

  double? _gramsPerUnit(ServingUnit unit) =>
      unit.gramsPerUnit ?? _servingMeasures[unit.name]?.grams;

  double? _mass(ServingUnit unit, double amount) {
    final grams = _gramsPerUnit(unit);
    if (grams == null) return null;
    final weight = amount * grams;
    return weight.isFinite && weight > 0 ? weight : null;
  }

  void _recordServingAmount(String text) {
    final unit = _servingUnit;
    if (unit == null) {
      _servingAmounts.clear();
      _servingGrams = null;
      if (ServingUnitLabel.parseLabel(text)
          case (final parsedUnit, final amount)) {
        _servingAmounts[parsedUnit] = amount;
        _servingGrams = _mass(parsedUnit, amount);
      }
      return;
    }
    final amount = double.tryParse(text);
    if (amount == null || !amount.isFinite || amount <= 0) {
      _servingAmounts.remove(unit);
      return;
    }
    if (_mass(unit, amount) case final grams?) {
      _servingGrams = grams;
      _servingAmounts.clear();
    }
    _servingAmounts[unit] = amount;
  }

  String _amountFor(ServingUnit unit) {
    if (_servingAmounts[unit] case final remembered?) {
      return _servingAmountText(remembered);
    }
    final portion = _servingGrams;
    final grams = _gramsPerUnit(unit);
    if (portion == null || grams == null) return '';
    final amount = portion / grams;
    if (!amount.isFinite || amount <= 0) return '';
    final rounded = double.parse(amount.toStringAsFixed(3));
    return _servingAmountText(rounded == 0 ? amount : rounded);
  }

  void _changeServingUnit(ServingUnit? unit) {
    if (unit == null || unit == _servingUnit) return;
    setState(() {
      _servingUnit = unit;
      _fields[1].text = _amountFor(unit);
    });
  }

  String? get _servingMeasureNote {
    final unit = _servingUnit;
    final measure = _servingMeasures[unit?.name];
    if (measure == null) return null;
    final description = measure.description;
    final name = unit == ServingUnit.cups ? 'cup' : 'item';
    final qualifier = description.isEmpty ? '' : ' ($description)';
    return '1 $name$qualifier ≈ ${_servingAmountText(measure.grams)} g';
  }

  Future<void> _loadServingMeasures(String id) async {
    try {
      final catalog = await FoodDataCentral.load();
      final measures = catalog.servingMeasures[id];
      if (!mounted || measures == null) return;
      setState(() {
        _servingMeasures = measures;
        if (_servingUnit case final unit?) {
          if (double.tryParse(_fields[1].text) case final amount?) {
            _servingGrams ??= _mass(unit, amount);
          } else if (_fields[1].text.isEmpty) {
            _fields[1].text = _amountFor(unit);
          }
        }
      });
    } catch (_) {
      // Weight units and manual serving amounts still work without the catalog.
    }
  }

  String _servingAmountText(double amount) =>
      amount.toString().replaceFirst(RegExp(r'\.0$'), '');

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    // Keep the same ID for edits and save retries.
    _id = entry?.id ?? createMealEntryId();
    _category = entry?.category ?? widget.category;
    final n = entry?.nutritionPerServing;
    final food = widget.food;
    final defaultServing = food == null
        ? ''
        : '${_servingAmountText(food.servingSize)} ${food.servingUnit}';
    _referenceFoodId = entry?.referenceFoodId ??
        (food?.source == 'usda_food_data_central' ? food!.id : null);
    final catalog = FoodDataCentral.loaded;
    _servingMeasures = catalog?.servingMeasures[_referenceFoodId] ?? const {};
    _servingGrams = entry?.servingGrams;
    var servingInput =
        entry?.servingLabel ?? widget.suggestedServingLabel ?? defaultServing;
    if (ServingUnitLabel.parseLabel(servingInput)
        case (final unit, final amount)) {
      _servingAmounts[unit] = amount;
      _servingGrams ??= _mass(unit, amount);
      _servingUnit = unit;
      servingInput = _servingAmountText(amount);
    }
    _fields = [
      entry?.foodName ?? food?.name ?? '',
      servingInput,
      '${entry?.servings ?? 1}',
      (n?.calories ?? food?.calories)?.toString() ?? '',
      (n?.protein ?? food?.protein)?.toString() ?? '',
      (n?.carbs ?? food?.carbs)?.toString() ?? '',
      (n?.fat ?? food?.fat)?.toString() ?? ''
    ].map((text) => TextEditingController(text: text)).toList();
    _detailsOpen = _previewNutrition == null ||
        _fields[0].text.trim().isEmpty ||
        _fields[1].text.trim().isEmpty;
    _editingDetails = _detailsOpen;
    if (catalog == null && _referenceFoodId != null) {
      unawaited(_loadServingMeasures(_referenceFoodId!));
    }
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

    if (!_form.currentState!.validate()) {
      setState(() {
        _detailsOpen = true;
        _editingDetails = true;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final entry = MealEntry(
          id: _id,
          date: widget.entry?.date ?? widget.date,
          category: _category,
          hour: widget.hour ?? widget.entry?.hour,
          minute: widget.minute ?? widget.entry?.minute,
          foodName: _fields[0].text.trim(),
          servingLabel: _servingLabel,
          servingUnit: _servingUnit,
          referenceFoodId: _referenceFoodId,
          servingGrams: _servingGrams,
          planned: widget.entry?.planned ?? false,
          details: widget.entry?.foodName == _fields[0].text.trim()
              ? widget.entry?.details
              : null,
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nutrition = _previewNutrition;
    final name = _fields[0].text.trim();
    final serving = _servingLabel;
    final goals = widget.goals;
    final localizations = MaterialLocalizations.of(context);
    final hour = widget.hour ?? widget.entry?.hour;
    final minute = widget.minute ?? widget.entry?.minute ?? 0;
    final date =
        localizations.formatMediumDate(widget.entry?.date ?? widget.date);
    final time = hour == null
        ? null
        : localizations.formatTimeOfDay(TimeOfDay(hour: hour, minute: minute));

    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.entry == null ? 'Add meal' : 'Edit meal'),
          centerTitle: false,
          backgroundColor: AppColors.ivory,
          automaticallyImplyLeading: !_saving,
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Form(
                key: _form,
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (widget.food != null ||
                                widget.entry != null ||
                                nutrition != null) ...[
                              MealNutritionSummaryCard(
                                  name: name, nutrition: nutrition),
                              if (widget.reviewNote case final note?)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(4, 10, 4, 0),
                                  child: Text(note,
                                      style: theme.textTheme.bodySmall),
                                ),
                              const SizedBox(height: 16),
                            ],
                            _destination(
                                context, time == null ? date : '$date · $time'),
                            if (nutrition != null &&
                                goals != null &&
                                [
                                  goals.calories,
                                  goals.protein,
                                  goals.fat,
                                  goals.carbs
                                ].any((value) => value > 0)) ...[
                              const SizedBox(height: 16),
                              _panel(
                                  child: _TargetImpact(
                                      nutrition: nutrition, goals: goals)),
                            ],
                            const SizedBox(height: 16),
                            _details(context),
                          ],
                        ),
                      ),
                    ),
                    _footer(context, serving),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _destination(BuildContext context, String when) => _panel(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.schedule, size: 18, color: AppColors.sage),
                const SizedBox(width: 8),
                Flexible(child: Text(when)),
              ],
            ),
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(120),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<MealCategory>(
                  value: _category,
                  isExpanded: true,
                  borderRadius: BorderRadius.circular(14),
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _category = value!),
                  items: [
                    for (final category in MealCategory.values)
                      DropdownMenuItem(
                        value: category,
                        child: Text(categoryLabel(category),
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );

  void _toggleDetails() {
    FocusScope.of(context).unfocus();
    setState(() => _detailsOpen = !_detailsOpen);
    if (_detailsOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final header = _detailsHeader.currentContext;
        if (header != null && _detailsOpen) {
          Scrollable.ensureVisible(header,
              duration: const Duration(milliseconds: 220));
        }
      });
    }
  }

  Widget _details(BuildContext context) => _panel(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            ListTile(
              key: _detailsHeader,
              leading: const Icon(Icons.receipt_long_outlined,
                  color: AppColors.pine),
              title: const Text('Meal details'),
              subtitle: const Text('Nutrition facts and serving size'),
              trailing:
                  Icon(_detailsOpen ? Icons.expand_less : Icons.expand_more),
              onTap: _saving ? null : _toggleDetails,
            ),
            if (_detailsOpen)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        onPressed: _saving
                            ? null
                            : () {
                                FocusScope.of(context).unfocus();
                                setState(
                                    () => _editingDetails = !_editingDetails);
                              },
                        child: Text(_editingDetails
                            ? 'View nutrition facts'
                            : 'Edit details'),
                      ),
                    ),
                    if (!_editingDetails)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Semantics(
                          container: true,
                          explicitChildNodes: true,
                          child: NutritionFactsPanel(
                            nutrition: _nutritionPerServing,
                            serving: _servingLabel,
                            servingsDescription: _servingMeasureNote,
                            showMissingAsZero: true,
                            proteinGoal: widget.goals?.protein,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            Visibility(
              visible: _detailsOpen && _editingDetails,
              maintainState: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _field(0),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<ServingUnit>(
                      key: const ValueKey('meal-serving-unit'),
                      initialValue: _servingUnit,
                      isExpanded: true,
                      decoration: _input('Serving unit (optional)'),
                      hint: const Text('Choose a unit'),
                      items: [
                        for (final unit in ServingUnit.values)
                          DropdownMenuItem(
                              value: unit, child: Text(unit.label)),
                      ],
                      onChanged: _saving ? null : _changeServingUnit,
                    ),
                    const SizedBox(height: 12),
                    _field(1),
                    const SizedBox(height: 18),
                    Text('Nutrition per serving',
                        style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 10),
                    LayoutBuilder(builder: (context, constraints) {
                      final largeText =
                          MediaQuery.textScalerOf(context).scale(14) > 20;
                      final double width = constraints.maxWidth;
                      final cellWidth =
                          width >= 250 && !largeText ? (width - 10) / 2 : width;
                      return Wrap(
                        spacing: 10,
                        runSpacing: 12,
                        children: [
                          for (var i = 3; i < _fields.length; i++)
                            SizedBox(width: cellWidth, child: _field(i)),
                        ],
                      );
                    }),
                  ],
                ),
              ),
            ),
          ],
        ),
      );

  Widget _footer(BuildContext context, String serving) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border:
            Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(error,
                      style: TextStyle(color: theme.colorScheme.error)),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: _field(2,
                      helper: serving.isEmpty ? null : 'Each: $serving'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    style:
                        FilledButton.styleFrom(minimumSize: const Size(0, 54)),
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Save meal',
                        textAlign: TextAlign.center),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _panel(
          {required Widget child,
          EdgeInsetsGeometry padding = const EdgeInsets.all(16)}) =>
      Card(
        margin: EdgeInsets.zero,
        color: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: Padding(padding: padding, child: child),
      );

  InputDecoration _input(String label, {String? helper, String? suffix}) =>
      InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 3,
        suffixText: suffix,
        errorMaxLines: 3,
        filled: true,
        fillColor: AppColors.ivory,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      );

  Widget _field(int index, {String? helper}) {
    final unit = index == 1 ? _servingUnit : null;
    final freeText = index < 2 && unit == null;
    final needsPositiveAmount = unit != null || index == 2;
    return TextFormField(
      key: ValueKey('meal-field-$index'),
      controller: _fields[index],
      onChanged: (text) {
        if (index == 1) _recordServingAmount(text);
        setState(() {});
      },
      enabled: !_saving,
      decoration: _input(
        unit == null ? _labels[index] : 'Serving size',
        helper: unit == null
            ? helper
            : _servingMeasureNote ??
                switch (unit) {
                  ServingUnit.cups =>
                    'Cup weight unavailable. Enter the equivalent amount.',
                  ServingUnit.count =>
                    'Enter how many pieces or items make up one serving.',
                  _ => 'Equivalent amount for one serving',
                },
        suffix: unit?.abbreviation,
      ),
      keyboardType: freeText
          ? TextInputType.text
          : const TextInputType.numberWithOptions(decimal: true),
      validator: (text) {
        if (freeText) return (text ?? '').trim().isEmpty ? 'Required' : null;
        final value = double.tryParse(text ?? '');
        if (value == null ||
            !value.isFinite ||
            (needsPositiveAmount ? value <= 0 : value < 0)) {
          return needsPositiveAmount
              ? 'Enter a positive number'
              : 'Enter zero or a positive number';
        }
        return null;
      },
    );
  }
}

class _TargetImpact extends StatelessWidget {
  const _TargetImpact({required this.nutrition, required this.goals});

  final NutritionValues nutrition;
  final NutritionGoals goals;

  @override
  Widget build(BuildContext context) {
    final metrics = [
      ('Calories', nutrition.calories, goals.calories, AppColors.coral),
      ('Protein', nutrition.protein, goals.protein, AppColors.gold),
      ('Fat', nutrition.fat, goals.fat, AppColors.sage),
      ('Carbs', nutrition.carbs, goals.carbs, AppColors.pine),
    ].where((metric) => metric.$3 > 0);
    if (metrics.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Impact on daily targets',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 14),
        LayoutBuilder(builder: (context, constraints) {
          final largeText = MediaQuery.textScalerOf(context).scale(12) > 17;
          final columns = constraints.maxWidth >= 256 && !largeText ? 4 : 2;
          return Wrap(
            alignment: WrapAlignment.center,
            runSpacing: 14,
            children: [
              for (final (label, value, target, color) in metrics)
                SizedBox(
                  width: constraints.maxWidth / columns,
                  child: _TargetRing(
                      label: label, fraction: value / target, color: color),
                ),
            ],
          );
        }),
      ],
    );
  }
}

class _TargetRing extends StatelessWidget {
  const _TargetRing(
      {required this.label, required this.fraction, required this.color});

  final String label;
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final percent = fraction * 100;
    final caption = percent >= 1000 ? '999%+' : '${percent.round()}%';
    return Semantics(
      excludeSemantics: true,
      label: '$label, $caption of daily target',
      child: Column(
        children: [
          SizedBox.square(
            dimension: 52,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: CircularProgressIndicator(
                    value: fraction.clamp(0.0, 1.0),
                    strokeWidth: 3.5,
                    color: color,
                    backgroundColor: color.withValues(alpha: .15),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(caption,
                          style: const TextStyle(fontWeight: FontWeight.w700))),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(label,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium),
        ],
      ),
    );
  }
}
