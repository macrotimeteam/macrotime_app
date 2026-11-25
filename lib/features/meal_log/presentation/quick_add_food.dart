import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

class QuickAddFood extends StatefulWidget {
  const QuickAddFood({super.key, required this.onReview});

  final ValueChanged<FoodLogSelection>? onReview;

  @override
  State<QuickAddFood> createState() => _QuickAddFoodState();
}

class _QuickAddFoodState extends State<QuickAddFood> {
  final _name = TextEditingController();
  final _energy = TextEditingController();
  final _protein = TextEditingController();
  final _fat = TextEditingController();
  final _carbs = TextEditingController();
  bool _kilojoules = false;

  double? _read(TextEditingController controller) {
    final number = double.tryParse(controller.text.trim().replaceAll(',', '.'));
    return number != null && number.isFinite && number >= 0 ? number : null;
  }

  @override
  Widget build(BuildContext context) {
    final protein = _read(_protein);
    final fat = _read(_fat);
    final carbs = _read(_carbs);
    final sum = 4 * ((protein ?? 0) + (carbs ?? 0)) + 9 * (fat ?? 0);
    final energy = _read(_energy);
    final calories =
        energy == null ? sum : (_kilojoules ? energy / 4.184 : energy);
    final controllers = [_energy, _protein, _fat, _carbs];
    final hasValue = controllers.any((field) => _read(field) != null);
    final valid = hasValue &&
        sum.isFinite &&
        controllers.every(
          (field) => field.text.trim().isEmpty || _read(field) != null,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
            children: [
              Text('Known nutrition',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  Expanded(
                      child: _numeric(
                          _energy, 'Energy', _kilojoules ? 'kJ' : 'kcal')),
                  DropdownButton<bool>(
                    value: _kilojoules,
                    items: const [
                      DropdownMenuItem(value: false, child: Text('kcal')),
                      DropdownMenuItem(value: true, child: Text('kJ')),
                    ],
                    onChanged: (useKilojoules) =>
                        setState(() => _kilojoules = useKilojoules!),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                  'Energy from entered macros: ${sum.isFinite ? sum.round() : 0} kcal'),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                  final fields = [
                    _numeric(_protein, 'Protein', 'g'),
                    _numeric(_fat, 'Fat', 'g'),
                    _numeric(_carbs, 'Carbs', 'g'),
                  ];
                  if (constraints.maxWidth < 270 * scale) {
                    return Column(spacing: 8, children: fields);
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      for (final field in fields) Expanded(child: field)
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              const Text('Blank macros add 0 g to your totals.'),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'Food name (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: FilledButton.icon(
            onPressed: !valid || widget.onReview == null
                ? null
                : () {
                    final name = _name.text.trim();
                    widget.onReview!(FoodLogSelection(FoodRecord(
                      id: 'quick-add',
                      name: name.isEmpty ? 'Quick add' : name,
                      type: 'generic',
                      servingSize: 1,
                      servingUnit: 'serving',
                      calories: calories,
                      protein: protein ?? 0,
                      carbs: carbs ?? 0,
                      fat: fat ?? 0,
                    )));
                  },
            icon: const Icon(Icons.checklist),
            label: const Text('Review entry'),
          ),
        ),
      ],
    );
  }

  Widget _numeric(TextEditingController controller, String label, String unit) {
    final invalid =
        controller.text.trim().isNotEmpty && _read(controller) == null;
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        suffixText: unit,
        filled: true,
        fillColor: Colors.white,
        border: const OutlineInputBorder(),
        helperText: invalid ? 'Invalid number' : null,
        helperStyle: const TextStyle(color: AppColors.coral),
      ),
    );
  }

  @override
  void dispose() {
    for (final controller in [_name, _energy, _protein, _fat, _carbs]) {
      controller.dispose();
    }
    super.dispose();
  }
}
