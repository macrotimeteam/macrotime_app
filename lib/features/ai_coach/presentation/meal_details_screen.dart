import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/core/widgets/nutrition_facts_panel.dart';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/presentation/meal_nutrition_summary_card.dart';
import 'package:macro_time/features/meal_log/presentation/meal_serving_footer.dart';

class MealDetailsScreen extends StatefulWidget {
  const MealDetailsScreen({super.key, required MealPreview meal})
      : meal = meal,
        entry = null,
        onSave = null;

  const MealDetailsScreen.logged({
    super.key,
    required MealEntry entry,
    required this.onSave,
  })  : entry = entry,
        meal = null;

  final MealPreview? meal;
  final MealEntry? entry;
  final Future<void> Function(MealEntry)? onSave;

  @override
  State<MealDetailsScreen> createState() => _MealDetailsScreenState();
}

class _MealDetailsScreenState extends State<MealDetailsScreen> {
  late final TextEditingController _servings = TextEditingController(
      text: (widget.entry?.servings ?? 1)
          .toString()
          .replaceFirst(RegExp(r'\.0$'), ''));
  final _form = GlobalKey<FormState>();
  bool _saving = false;

  @override
  void dispose() {
    _servings.dispose();
    super.dispose();
  }

  double? get _quantity {
    final amount = double.tryParse(_servings.text.trim());
    final values = widget.entry?.nutritionPerServing;
    if (amount == null || !amount.isFinite || amount <= 0 || values == null)
      return null;
    final scalable = [
      values.calories,
      values.protein,
      values.carbs,
      values.fat,
      ...?widget.entry?.details?.nutrition.values.values,
      ...?widget.entry?.details?.ingredients.map((item) => item.amount),
    ];
    return scalable.every((value) => (value * amount).isFinite) ? amount : null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final entry = widget.entry!;
    final updated = entry.copyWith(servings: _quantity);
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      await widget.onSave!(updated);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update servings. Try again.')),
      );
      setState(() => _saving = false);
    }
  }

  Widget _surface(Widget child) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(18)),
        child: child,
      );

  Widget _heading(String text) => Semantics(
      header: true,
      child: Text(text,
          style: AppFonts.sectionHeading
              .copyWith(color: AppColors.pine, fontSize: 20)));

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final meal = entry?.details ?? widget.meal;
    final source = meal?.source;
    final hasRecipe = source == null && (meal?.ingredients.isNotEmpty ?? false);
    final adjustable = entry != null && source == null && widget.onSave != null;
    final hour = entry == null
        ? int.tryParse(meal?.time?.substring(0, 2) ?? '')
        : entry.hour;
    final minute = entry == null
        ? int.tryParse(meal?.time?.substring(3) ?? '')
        : entry.minute;
    final time = hour == null
        ? null
        : TimeOfDay(hour: hour, minute: minute ?? 0).format(context);
    final day = entry?.date ?? meal?.date;
    final slot = entry?.category.name ?? meal!.slot;
    final quantity =
        adjustable ? _quantity ?? entry.servings : entry?.servings ?? 1;
    final serving = entry?.servingLabel ?? meal!.serving;
    final portion =
        quantity == 1 ? serving : '${numberLabel(quantity)} × $serving';
    final saved = entry?.nutritionPerServing;
    final basis = <String, double>{
      if (meal != null) ...meal.nutrition.values,
      if (saved != null) ...{
        'calories': saved.calories,
        'protein': saved.protein,
        'carbs': saved.carbs,
        'fat': saved.fat,
      },
    };
    final nutrition = basis.map((key, value) =>
        MapEntry(key, entry == null ? value : value * quantity));
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(title: const Text('Meal details')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            _surface(Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text([slot.toUpperCase(), if (time != null) time].join(' · '),
                    style: AppFonts.body.copyWith(
                        fontWeight: FontWeight.w700, color: AppColors.pine)),
                if (day != null)
                  Text(MaterialLocalizations.of(context).formatFullDate(day)),
                if (!adjustable) ...[
                  const SizedBox(height: 6),
                  Text('Serving: $portion'),
                ],
                if (source != null)
                  Text(source.estimated
                      ? 'Estimated nutrition from ${source.name}'
                      : 'Nutrition source: ${source.name}'),
              ],
            )),
            if (widget.meal != null && hasRecipe)
              const Padding(
                padding: EdgeInsets.fromLTRB(3, 10, 3, 0),
                child: Text('Estimated nutrition. Nothing has been saved.'),
              ),
            const SizedBox(height: 12),
            if (hasRecipe) ...[
              _heading('Nutrition summary'),
              const SizedBox(height: 8),
            ],
            MealNutritionSummaryCard(
              name: entry?.foodName ?? meal!.name,
              nutrition: NutritionValues(
                calories: nutrition['calories']!,
                protein: nutrition['protein']!,
                fat: nutrition['fat']!,
                carbs: nutrition['carbs']!,
              ),
            ),
            const SizedBox(height: 12),
            if (hasRecipe) ...[
              const SizedBox(height: 16),
              _surface(Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _heading('Ingredients'),
                    const SizedBox(height: 4),
                    Text('For $portion',
                        style: AppFonts.body
                            .copyWith(color: AppColors.sage, fontSize: 13)),
                    for (final ingredient in meal!.ingredients)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                  child: Text(
                                      ingredient.displayName ??
                                          [
                                            ingredient.name,
                                            if (ingredient.preparation
                                                case final preparation?)
                                              preparation
                                          ].join(', '),
                                      style: AppFonts.body)),
                              const SizedBox(width: 10),
                              Text(
                                  '${numberLabel(ingredient.amount * quantity)} ${ingredient.unit}',
                                  style: AppFonts.body.copyWith(
                                      color: AppColors.pine,
                                      fontWeight: FontWeight.w700)),
                            ]),
                      ),
                  ])),
              const SizedBox(height: 16),
              _surface(Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _heading('Instructions'),
                    if (quantity != 1)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                            'Use the scaled amounts above. Cooking times may vary with batch size.'),
                      ),
                    const SizedBox(height: 8),
                    for (final (index, step) in meal.instructions.indexed)
                      _instruction(index + 1, step),
                  ])),
            ],
            const SizedBox(height: 16),
            NutritionFactsPanel(
              nutrition: nutrition,
              serving: portion,
              sourceNote:
                  hasRecipe ? 'Estimated from food database values.' : null,
            ),
          ],
        ),
      ),
      bottomNavigationBar: adjustable
          ? Padding(
              padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: SafeArea(
                top: false,
                child: Form(
                  key: _form,
                  child: MealServingFooter(
                    field: TextFormField(
                      controller: _servings,
                      enabled: !_saving,
                      decoration: InputDecoration(
                        labelText: 'Servings',
                        helperText: 'Each: $serving',
                        helperMaxLines: 3,
                        errorMaxLines: 3,
                        filled: true,
                        fillColor: AppColors.ivory,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 14),
                      ),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      validator: (_) => _quantity == null
                          ? 'Enter a number greater than 0.'
                          : null,
                    ),
                    onSave:
                        _saving || _quantity == entry.servings ? null : _save,
                    saveLabel: _saving ? 'Saving…' : 'Save servings',
                  ),
                ),
              ),
            )
          : null,
    );
  }

  Widget _instruction(int number, String step) {
    final directions = step.replaceFirst(RegExp(r'^\d+[.)]\s+'), '');
    final divider = directions.indexOf('|');
    final title = divider > 0 ? directions.substring(0, divider).trim() : null;
    final body =
        divider > 0 ? directions.substring(divider + 1).trim() : directions;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$number.',
            style: AppFonts.body
                .copyWith(color: AppColors.pine, fontWeight: FontWeight.w700)),
        const SizedBox(width: 10),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(title,
                    style: AppFonts.body.copyWith(fontWeight: FontWeight.w700)),
              ),
            Text(body, style: AppFonts.body.copyWith(height: 1.45)),
          ]),
        ),
      ]),
    );
  }
}
