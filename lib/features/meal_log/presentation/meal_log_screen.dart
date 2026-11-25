import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/models/daily_nutrition_summary.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/weekly_nutrition_summary.dart';
import 'package:macro_time/features/meal_log/presentation/batch_meal_log_screen.dart';
import 'package:macro_time/features/meal_log/presentation/meal_entry_form.dart';
import 'package:macro_time/features/meal_log/repositories/default_meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';
import 'package:macro_time/features/meal_log/services/nutrition_calculator.dart';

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
      final weeklySummary = await _repository!.loadWeeklySummary(date);
      if (!mounted || request != _request) return;
      setState(() {
        _entries = entries;
        _summary = summary;
        _weeklySummary = weeklySummary;
      });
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
        builder: (_) => BatchMealLogScreen(date: _date, repository: repository),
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
      lastDate: _lastDate,
    );
    if (date != null && mounted) await _selectDate(date);
  }

  Future<void> _selectDate(DateTime date) async {
    if (date == _date) return;
    setState(() => _date = date);
    await _load();
  }

  DateTime _offsetDate(int days) =>
      DateTime(_date.year, _date.month, _date.day + days);

  // A missing entry opens Add; an existing entry saves changes under its old ID.
  Future<void> _edit(MealCategory category, [MealEntry? entry]) async {
    final repository = _repository;
    if (repository == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MealEntryForm(
          date: _date,
          category: category,
          entry: entry,
          onDelete: entry == null ? null : (meal) => repository.delete(meal.id),
          onSave: (value) =>
              entry == null ? repository.add(value) : repository.update(value),
        ),
      ),
    );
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
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
    });
    try {
      await _repository!.delete(
        entry.id,
      ); // Identity remains safe even when rows move.
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not delete the meal. Please retry.'),
          ),
        );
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
    final localizations = MaterialLocalizations.of(context);
    final summary = _summary;
    final weeklySummary = _weeklySummary;
    final sundayOffset = _date.weekday % DateTime.daysPerWeek;
    final week = List.generate(
      DateTime.daysPerWeek,
      (index) => _offsetDate(index - sundayOffset),
    );

    return ColoredBox(
      color: AppColors.ivory,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            Semantics(
              header: true,
              child: Text(
                'Meal Log',
                style: theme.headlineSmall?.copyWith(
                  color: AppColors.charcoal,
                  fontFamily: 'Georgia',
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (widget.repository == null && isMealLogPreview)
              const Text('Browser preview — meals clear on refresh.'),
            const SizedBox(height: 6),
            Row(
              children: [
                IconButton(
                  tooltip: 'Previous day',
                  color: AppColors.pine,
                  onPressed: _busy || !_date.isAfter(_firstDate)
                      ? null
                      : () => _selectDate(_offsetDate(-1)),
                  icon: const Icon(Icons.chevron_left_rounded, size: 30),
                ),
                Expanded(
                  child: TextButton(
                    key: const ValueKey('meal-date'),
                    onPressed: _busy ? null : _chooseDate,
                    child: Text(
                      localizations.formatMediumDate(_date),
                      textAlign: TextAlign.center,
                      style: theme.titleLarge?.copyWith(
                        color: AppColors.charcoal,
                        fontFamily: 'Georgia',
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next day',
                  color: AppColors.pine,
                  onPressed: _busy || !_date.isBefore(_lastDate)
                      ? null
                      : () => _selectDate(_offsetDate(1)),
                  icon: const Icon(Icons.chevron_right_rounded, size: 30),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                for (final day in week)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: _WeekDay(
                        day: day,
                        selected: DateUtils.isSameDay(day, _date),
                        onTap:
                            _busy ||
                                day.isBefore(_firstDate) ||
                                day.isAfter(_lastDate)
                            ? null
                            : () => _selectDate(day),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (_error != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_error!, style: theme.bodyLarge),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            if (summary != null)
              _NutritionSection(
                title: 'Daily nutrition',
                calories: summary.calories,
                protein: summary.protein,
                carbs: summary.carbs,
                fat: summary.fat,
              ),
            if (weeklySummary != null) ...[
              const SizedBox(height: 12),
              _NutritionSection(
                title: 'Weekly nutrition',
                entryCount: weeklySummary.entryCount,
                calories: weeklySummary.calories,
                protein: weeklySummary.protein,
                carbs: weeklySummary.carbs,
                fat: weeklySummary.fat,
              ),
            ],
            if (enabled) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _openBatchLog,
                icon: const Icon(Icons.playlist_add),
                label: const Text('Log Multiple Meals'),
              ),
              if (_entries.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('No meals logged for this date.'),
                ),
            ],
            const SizedBox(height: 6),
            for (final category in MealCategory.values)
              _MealSection(
                category: category,
                entries: _entries.where((entry) => entry.category == category),
                onAdd: enabled ? () => _edit(category) : null,
                onEdit: enabled ? (entry) => _edit(category, entry) : null,
                onDelete: enabled ? _delete : null,
              ),
          ],
        ),
      ),
    );
  }
}

class _WeekDay extends StatelessWidget {
  const _WeekDay({
    required this.day,
    required this.selected,
    required this.onTap,
  });

  final DateTime day;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final color = selected ? AppColors.pine : Colors.white;
    final radius = BorderRadius.circular(14);
    return Semantics(
      selected: selected,
      button: true,
      enabled: onTap != null,
      label: localizations.formatFullDate(day),
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: color,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected ? color : AppColors.sage.withValues(alpha: .2),
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 9),
            child: Column(
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    localizations.narrowWeekdays[day.weekday % 7],
                    style: TextStyle(
                      color: selected ? AppColors.ivory : AppColors.sage,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    localizations.formatDecimal(day.day),
                    style: TextStyle(
                      color: selected ? AppColors.gold : AppColors.charcoal,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NutritionSection extends StatelessWidget {
  const _NutritionSection({
    required this.title,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    this.entryCount,
  });

  final String title;
  final double calories;
  final double protein;
  final double carbs;
  final double fat;
  final int? entryCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final calorieLabel = entryCount == null ? 'Calories' : 'Weekly calories';
    final metrics = [
      (
        calorieLabel,
        calories,
        'kcal',
        Icons.local_fire_department_outlined,
        AppColors.coral,
      ),
      ('Protein', protein, 'g', Icons.egg_outlined, AppColors.gold),
      ('Fat', fat, 'g', Icons.water_drop_outlined, AppColors.sage),
      ('Carbs', carbs, 'g', Icons.grain_rounded, AppColors.pine),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: theme.titleMedium?.copyWith(
              color: AppColors.pine,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (entryCount != null) Text('Meals logged: $entryCount'),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 8.0;
            final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
            final tileWidth = constraints.maxWidth >= 270 * scale
                ? (constraints.maxWidth - gap) / 2
                : constraints.maxWidth;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final (label, value, unit, icon, color) in metrics)
                  Container(
                    width: tileWidth,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: color.withValues(alpha: .36)),
                    ),
                    child: Row(
                      children: [
                        ExcludeSemantics(
                          child: Container(
                            width: 23,
                            height: 23,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: color),
                            ),
                            child: Icon(
                              icon,
                              size: 14,
                              color: AppColors.charcoal,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '$label: ${value.toStringAsFixed(1)} $unit',
                            style: theme.bodySmall?.copyWith(
                              color: AppColors.charcoal,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _MealSection extends StatelessWidget {
  const _MealSection({
    required this.category,
    required this.entries,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
  });

  final MealCategory category;
  final Iterable<MealEntry> entries;
  final VoidCallback? onAdd;
  final ValueChanged<MealEntry>? onEdit;
  final ValueChanged<MealEntry>? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final label = categoryLabel(category);
    final lineColor = AppColors.sage.withValues(alpha: .24);
    final radius = BorderRadius.circular(16);
    return Stack(
      children: [
        Positioned(
          left: 4,
          top: 15,
          bottom: 0,
          child: ColoredBox(color: lineColor, child: const SizedBox(width: 2)),
        ),
        Positioned(
          left: 0,
          top: 12,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.sage,
              shape: BoxShape.circle,
            ),
            child: const SizedBox.square(dimension: 10),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 20, top: 6, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  label,
                  style: theme.titleMedium?.copyWith(
                    color: AppColors.pine,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              for (final entry in entries)
                Container(
                  key: ValueKey(entry.id),
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: radius,
                    border: Border.all(color: lineColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.foodName,
                        style: theme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${entry.servings} × ${entry.servingLabel}',
                        style: theme.bodySmall?.copyWith(color: AppColors.sage),
                      ),
                      Wrap(
                        children: [
                          TextButton(
                            onPressed: onEdit == null
                                ? null
                                : () => onEdit!(entry),
                            child: const Text('Edit'),
                          ),
                          TextButton(
                            onPressed: onDelete == null
                                ? null
                                : () => onDelete!(entry),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              TextButton.icon(
                onPressed: onAdd,
                style: TextButton.styleFrom(
                  backgroundColor: Colors.white,
                  side: BorderSide(color: lineColor),
                  shape: RoundedRectangleBorder(borderRadius: radius),
                ),
                icon: const Icon(Icons.add_rounded),
                label: Text('Add $label'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
