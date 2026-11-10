import 'package:macro_time/features/meal_log/presentation/batch_meal_log_screen.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/models/daily_nutrition_summary.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/presentation/meal_entry_form.dart';
import 'package:macro_time/features/meal_log/repositories/default_meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';
import 'package:macro_time/features/meal_log/services/nutrition_calculator.dart';
import 'package:macro_time/features/meal_log/models/weekly_nutrition_summary.dart';

/// Shows meals and nutrition totals for one selected calendar day.
/// An injected repository supports tests; otherwise the platform factory is used.
class MealLogScreen extends StatefulWidget {
  const MealLogScreen({super.key, this.repository, this.initialDate});
  final MealLogRepository? repository;
  final DateTime? initialDate;
  @override
  State<MealLogScreen> createState() => _MealLogScreenState();
}

class _MealLogScreenState extends State<MealLogScreen> {
  // Share these bounds between the arrows and picker to keep every date valid.
  static final _firstDate = DateTime(1900);
  static final _lastDate = DateTime(2100, 12, 31);
  MealLogRepository? _repository;
  late DateTime _date;
  List<MealEntry> _entries = [];
DailyNutritionSummary? _summary;
WeeklyNutritionSummary? _weeklySummary;
bool _loading = true;
  bool _busy = false;
  String? _error;
  int _request = 0;
  @override
  void initState() {
    super.initState();
    final date = widget.initialDate ?? DateTime.now();
    // Ignore time of day and clamp an injected date to the supported UI range.
    final day = DateTime(date.year, date.month, date.day);
    _date = day.isBefore(_firstDate)
        ? _firstDate
        : day.isAfter(_lastDate)
            ? _lastDate
            : day;
    _load();
  }

  // Load entries first, then derive totals from the same list to avoid mismatches.
  Future<void> _load() async {
    final request =
        ++_request; // An older date load must not replace newer results.
    final date = _date;
    setState(() {
      _loading = true;
      _error = null;
      _entries = [];
      _summary = null;
      _weeklySummary = null;
      });
    try {
      _repository ??=
          widget.repository ?? await createDefaultMealLogRepository();
      final entries = await _repository!.loadForDate(date);
      final summary = const NutritionCalculator().forDay(date, entries);
      /// Start the seven-day summary on the selected date.
      final weeklySummary = await _repository!.loadWeeklySummary(date);
      if (!mounted || request != _request) return;
     setState(() {
  _entries = entries;
  _summary = summary;
  _weeklySummary = weeklySummary;
}); ///Publish meals and matching totals together.
    } on MealLogStorageException catch (error) {
      if (mounted && request == _request) {
        setState(() {
          _error = error.message;
        });
      }
    } catch (_) {
      if (mounted && request == _request) {
        setState(() {
          _error = 'Could not load meals or calculate totals. Please retry.';
        });
      }
    } finally {
      if (mounted && request == _request) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _openBatchLog() async {
    final repository = _repository;
    if (repository == null) return;

    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => BatchMealLogScreen(
          date: _date,
          repository: repository,
        ),
      ),
    );

    if (saved == true && mounted) {
      await _load();
    }
  }
  // Cancelling the picker keeps the selected day and its meals unchanged.
  Future<void> _chooseDate() async {
    final date = await showDatePicker(
        context: context,
        initialDate: _date,
        firstDate: _firstDate,
        lastDate: _lastDate);
    if (date != null && mounted) {
      setState(() {
        _date = date;
      });
      await _load();
    }
  }

  // A missing entry opens Add; an existing entry saves changes under its old ID.
  Future<void> _edit(MealCategory category, [MealEntry? entry]) async {
    final repository = _repository;
    if (repository == null) return;
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => MealEntryForm(
            date: _date,
            category: category,
            entry: entry,
            onDelete: entry == null
                ? null
                : (meal) => repository.delete(meal.id),
            onSave: (value) => entry == null
                ? repository.add(value)
                : repository.update(value))));
    if (saved == true && mounted) {
      await _load(); // Refresh only after confirmed success.
    }
  }

  // Ask before deleting, and target the stable ID rather than the row position.
  Future<void> _delete(MealEntry entry) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('Delete meal?'),
                content: Text('Remove ${entry.foodName}?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Delete'))
                ]));
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
    });
    try {
      await _repository!
          .delete(entry.id); // Identity remains safe even when rows move.
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not delete the meal. Please retry.')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !_loading && !_busy && _error == null;
    final theme = Theme.of(context).textTheme;
    return SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
      Semantics(
          header: true, child: Text('Meal Log', style: theme.headlineSmall)),
      if (widget.repository == null && isMealLogPreview)
        const Text('Browser preview — meals clear on refresh.'),
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        IconButton(
            tooltip: 'Previous day',
            onPressed: _busy || !_date.isAfter(_firstDate)
                ? null
                : () {
                    setState(() {
                      _date = DateTime(_date.year, _date.month, _date.day - 1);
                    });
                    _load();
                  },
            icon: const Icon(Icons.chevron_left)),
        TextButton(
            key: const ValueKey('meal-date'),
            onPressed: _busy ? null : _chooseDate,
            child: Text(
                MaterialLocalizations.of(context).formatMediumDate(_date))),
        IconButton(
            tooltip: 'Next day',
            onPressed: _busy || !_date.isBefore(_lastDate)
                ? null
                : () {
                    setState(() {
                      _date = DateTime(_date.year, _date.month, _date.day + 1);
                    });
                    _load();
                  },
            icon: const Icon(Icons.chevron_right)),
      ]),
      if (enabled)
        OutlinedButton.icon(
          onPressed: _openBatchLog,
          icon: const Icon(Icons.playlist_add),
          label: const Text('Log Multiple Meals'),
        ),
      if (_loading)
        const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator())),
      if (_error != null)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_error!, style: theme.bodyLarge),
          TextButton(onPressed: _load, child: const Text('Retry'))
        ]),
      if (_summary != null)
        Card(
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                          header: true,
                          child:
                              Text('Daily nutrition', style: theme.titleLarge)),
                      // Round only for display; calculations retain their full precision.
                     Text(
  'Calories: ${_summary!.calories.toStringAsFixed(1)} kcal',
),
Text(
  'Protein: ${_summary!.protein.toStringAsFixed(1)} g',
),
Text(
  'Carbs: ${_summary!.carbs.toStringAsFixed(1)} g',
),
Text(
  'Fat: ${_summary!.fat.toStringAsFixed(1)} g',
),
                    ]))),
  if (_weeklySummary != null)
  Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Weekly nutrition', style: theme.titleLarge),
          const SizedBox(height: 8),
          Text('Meals logged: ${_weeklySummary!.entryCount}'),
          Text(
            'Weekly calories: ${_weeklySummary!.calories.toStringAsFixed(1)} kcal',
          ),
          Text(
            'Protein: ${_weeklySummary!.protein.toStringAsFixed(1)} g',
          ),
          Text(
            'Carbs: ${_weeklySummary!.carbs.toStringAsFixed(1)} g',
          ),
          Text(
            'Fat: ${_weeklySummary!.fat.toStringAsFixed(1)} g',
          ),
        ],
      ),
    ),
  ),
      if (enabled && _entries.isEmpty)
        const Text('No meals logged for this date.'),
      for (final category in MealCategory.values)
        Card(
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                          header: true,
                          child: Text(categoryLabel(category),
                              style: theme.titleLarge
                                  ?.copyWith(color: AppColors.pine))),
                      if (enabled &&
                          !_entries.any((entry) => entry.category == category))
                        const Text('No entries yet.'),
                      for (final entry in _entries
                          .where((entry) => entry.category == category))
                        Column(
                            key: ValueKey(entry.id),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Divider(),
                              Text(entry.foodName, style: theme.titleMedium),
                              Text('${entry.servings} × ${entry.servingLabel}'),
                              Wrap(children: [
                                TextButton(
                                    onPressed: enabled
                                        ? () => _edit(category, entry)
                                        : null,
                                    child: const Text('Edit')),
                                TextButton(
                                    onPressed:
                                        enabled ? () => _delete(entry) : null,
                                    child: const Text('Delete'))
                              ]),
                            ]),
                      TextButton.icon(
                          onPressed: enabled ? () => _edit(category) : null,
                          icon: const Icon(Icons.add),
                          label: Text('Add ${categoryLabel(category)}')),
                    ]))),
    ]));
  }
}
