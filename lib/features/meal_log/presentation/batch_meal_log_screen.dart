import 'package:flutter/material.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/presentation/meal_entry_form.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';

class BatchMealLogScreen extends StatefulWidget {
  const BatchMealLogScreen({
    super.key,
    required this.date,
    required this.repository,
    this.goals,
  });

  final DateTime date;
  final MealLogRepository repository;
  final NutritionGoals? goals;

  @override
  State<BatchMealLogScreen> createState() => _BatchMealLogScreenState();
}

class _BatchMealLogScreenState extends State<BatchMealLogScreen> {
  final List<MealEntry> _pending = [];
  bool _saving = false;
  String? _error;

  Future<void> _addMeal() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MealEntryForm(
          date: widget.date,
          category: MealCategory.breakfast,
          goals: widget.goals,
          onSave: (entry) async {
            setState(() => _pending.add(entry));
          },
        ),
      ),
    );
  }

  Future<void> _saveBatch() async {
    if (_saving || _pending.isEmpty) return;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.repository.addBatch(_pending);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not save meals. Please retry.';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Log Multiple Meals')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final entry in _pending)
              ListTile(
                title: Text(entry.foodName),
                subtitle: Text(
                  '${entry.servings} × ${entry.servingLabel}',
                ),
                trailing: IconButton(
                  tooltip: 'Remove pending meal',
                  icon: const Icon(Icons.close),
                  onPressed: _saving
                      ? null
                      : () => setState(() => _pending.remove(entry)),
                ),
              ),
            if (_error != null) Text(_error!),
            OutlinedButton.icon(
              onPressed: _saving ? null : _addMeal,
              icon: const Icon(Icons.add),
              label: const Text('Add another meal'),
            ),
            ElevatedButton(
              onPressed: _saving || _pending.isEmpty ? null : _saveBatch,
              child: const Text('Save all meals'),
            ),
          ],
        ),
      );
}
