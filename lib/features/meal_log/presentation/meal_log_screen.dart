import 'package:flutter/material.dart';
import 'package:flutter/physics.dart' show Simulation;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/widgets/food_icon.dart';
import 'package:macro_time/features/ai_coach/presentation/meal_details_screen.dart';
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
import 'package:macro_time/features/meal_log/services/meal_entry_id.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';
import 'package:macro_time/features/profile/data/local_food_repository.dart';
import 'package:macro_time/features/profile/data/food_repository.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';
import 'package:macro_time/features/profile/presentation/food_search_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Shows meals and nutrition totals for one selected calendar day.
/// An injected repository supports tests; otherwise the platform factory is used.
class MealLogScreen extends StatefulWidget {
  const MealLogScreen(
      {super.key,
      this.repository,
      this.profile,
      this.foods,
      this.userId = LocalProfileRepository.localUserId,
      this.initialDate,
      this.active = true,
      this.savedPlanLocation});
  final MealLogRepository? repository;
  final LocalProfileRepository? profile;
  final FoodRepository? foods;
  final String userId;
  final DateTime? initialDate;
  final bool active;
  final ({DateTime date, int revision})? savedPlanLocation;
  @override
  State<MealLogScreen> createState() => _MealLogScreenState();
}

final _defaultMealGoals = NutritionGoals.starter;

class _MealLogScreenState extends State<MealLogScreen> {
  // Share these bounds between the arrows and picker to keep every date valid.
  static final _firstDate = DateTime(1900);
  static final _lastDate = DateTime(2100, 12, 31);
  static final _firstMonday = DateTime.utc(1900); // 1 January was a Monday.
  static const _mealViewPreference = 'mealLog.groupByMeal';
  static const _mealOrder = [
    MealCategory.breakfast,
    MealCategory.lunch,
    MealCategory.snack,
    MealCategory.dinner,
  ];
  MealLogRepository? _repository;
  late DateTime _date;
  List<MealEntry> _entries = [];
  DailyNutritionSummary? _summary;
  WeeklyNutritionSummary? _weeklySummary;
  NutritionGoals? _goals;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  bool get _canEdit => !_loading && !_busy && _error == null;
  int _request = 0;
  int _loadedRevision = 0;
  bool _weekCollapsed = false;
  bool? _chosenMealView;
  final _loggedPhotoKey = GlobalKey();
  String? _loggedPhotoId;
  bool _revealLoggedPhoto = false;
  late final PageController _weekController;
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
    _weekController = PageController(
      initialPage: _weekPageFor(_date),
      keepPage: false,
    );
    _load();
    _loadMealView();
    if (widget.active) _loadGoals();
  }

  @override
  void didUpdateWidget(covariant MealLogScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) return;
    if (!oldWidget.active) _loadGoals();
    final location = widget.savedPlanLocation;
    if (location != null &&
        location != oldWidget.savedPlanLocation &&
        DateUtils.dateOnly(location.date) != _date) {
      _selectDate(DateUtils.dateOnly(location.date));
      return;
    }
    if ((!oldWidget.active ||
            widget.savedPlanLocation != oldWidget.savedPlanLocation) &&
        (_repository?.revision ?? 0) != _loadedRevision) _load();
  }

  @override
  void dispose() {
    _weekController.dispose();
    super.dispose();
  }

  Future<void> _loadGoals() async {
    try {
      final goals = await (widget.profile ?? LocalProfileRepository())
          .getConfirmedNutritionGoals(widget.userId);
      if (mounted) setState(() => _goals = goals);
    } catch (_) {
      // An unavailable profile should not prevent local meal logging.
    }
  }

  Future<void> _loadMealView() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (mounted && _chosenMealView == null) {
        setState(() => _chosenMealView =
            preferences.getBool(_mealViewPreference) ?? false);
      }
    } catch (_) {
      // The timeline is still available if the preference could not be read.
    }
  }

  Future<void> _changeMealView(bool groupByMeal) async {
    setState(() {
      _chosenMealView = groupByMeal;
      _weekCollapsed = false;
    });
    try {
      final preferences = await SharedPreferences.getInstance();
      if (_chosenMealView == groupByMeal) {
        await preferences.setBool(_mealViewPreference, groupByMeal);
      }
    } catch (_) {
      // Keep the current view even if saving its preference fails.
    }
  }

  Future<void> _quickAdd() {
    final now = TimeOfDay.now();
    return _searchFood(_categoryAt(now.hour), now.hour,
        quickAddMinute: now.minute);
  }

  MealCategory _categoryAt(int hour) => switch (hour) {
        < 11 => MealCategory.breakfast,
        < 14 => MealCategory.lunch,
        < 17 => MealCategory.snack,
        _ => MealCategory.dinner,
      };

  Future<void> _addAt(int hour) => _searchFood(_categoryAt(hour), hour);

  Future<void> _searchFood(MealCategory category, int? hour,
      {int? quickAddMinute}) async {
    if (!_canEdit) return;
    final quickAdd = quickAddMinute != null;
    var minute = quickAddMinute;
    final repository = _repository;
    if (repository == null) return;
    final date = _date;
    String? photoEntryId;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => StatefulBuilder(
          builder: (searchContext, updatePicker) => FoodSearchScreen(
            hour: hour,
            quickAdd: quickAdd,
            destinationControl: quickAdd
                ? ActionChip(
                    tooltip: 'Change log time',
                    avatar: const Icon(Icons.schedule, size: 16),
                    label: Text(MaterialLocalizations.of(searchContext)
                        .formatTimeOfDay(
                            TimeOfDay(hour: hour!, minute: minute!))),
                    onPressed: () async {
                      final chosen = await showTimePicker(
                        context: searchContext,
                        initialTime: TimeOfDay(hour: hour!, minute: minute!),
                      );
                      if (chosen == null || !searchContext.mounted) return;
                      updatePicker(() {
                        hour = chosen.hour;
                        minute = chosen.minute;
                        category = _categoryAt(chosen.hour);
                      });
                    },
                  )
                : null,
            onLogMultiple: quickAdd
                ? () => Navigator.of(searchContext).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => BatchMealLogScreen(
                            date: date,
                            repository: repository,
                            goals: _goals ?? _defaultMealGoals),
                      ),
                    )
                : null,
            calories: _summary?.calories,
            calorieGoal: (_goals ?? _defaultMealGoals).calories,
            repository: widget.foods ?? LocalFoodRepository(),
            onSaveDirect: (selection) async {
              final estimate = selection.food.source == 'meal_photo_estimate';
              final entry = MealEntry(
                id: createMealEntryId(),
                date: date,
                category: category,
                hour: hour,
                minute: minute,
                foodName: selection.food.name,
                servingLabel: estimate
                    ? '${selection.portion} (est.)'
                    : selection.portion,
                servings: 1,
                nutritionPerServing: selection.nutrition!,
              );
              await repository.add(entry);
              if (estimate) photoEntryId = entry.id;
            },
            onLogFood: (FoodLogSelection? selection) =>
                Navigator.of(searchContext).push<bool>(
              MaterialPageRoute(
                builder: (_) => MealEntryForm(
                  date: date,
                  category: category,
                  hour: hour,
                  minute: minute,
                  food: selection?.food,
                  suggestedServingLabel: selection?.servingLabel,
                  reviewNote: selection?.reviewNote,
                  goals: _goals ?? _defaultMealGoals,
                  onSave: repository.add,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (saved != true || !mounted) return;
    await _load();
    final id = photoEntryId;
    if (!mounted || id == null || !_entries.any((entry) => entry.id == id)) {
      return;
    }
    setState(() {
      _loggedPhotoId = id;
      _revealLoggedPhoto = true;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _loggedPhotoId != id) return;
    final row = _loggedPhotoKey.currentContext;
    if (row != null && row.mounted) {
      await Scrollable.ensureVisible(row, alignment: .2);
    }
    if (mounted && _loggedPhotoId == id) {
      setState(() => _revealLoggedPhoto = false);
    }
  }

  void _moveWeek(int weeks) {
    if (_busy) return;
    final day = _offsetDate(weeks * DateTime.daysPerWeek);
    final target = day.isBefore(_firstDate)
        ? _firstDate
        : day.isAfter(_lastDate)
            ? _lastDate
            : day;
    _selectDate(target);
  }

  static int _weekPageFor(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day)
          .difference(_firstMonday)
          .inDays ~/
      DateTime.daysPerWeek;

  bool _onWeekScrollEnd(ScrollEndNotification notification) {
    final page = _weekController.page?.round();
    if (notification.depth == 0 && page != null) {
      final delta = page - _weekPageFor(_date);
      if (delta != 0) _moveWeek(delta);
    }
    return false;
  }

  bool _onTimelineScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final offset = notification.metrics.pixels;
    if (!_weekCollapsed && offset > 18) {
      setState(() => _weekCollapsed = true);
    } else if (_weekCollapsed && offset <= 0) {
      setState(() => _weekCollapsed = false);
    }
    return false;
  }

  // Load entries first, then derive totals from the same list to avoid mismatches.
  Future<void> _load() async {
    final request =
        ++_request; // An older date load must not replace newer results.
    final date = _date;
    setState(() {
      _loading = true;
      _error = null;
      // Keep the scroll extent while refreshing the day already on screen.
      if (_summary?.date != date) {
        _entries = [];
        _summary = null;
        _weeklySummary = null;
      }
    });
    try {
      _repository ??=
          widget.repository ?? await createDefaultMealLogRepository();
      final revision = _repository!.revision;
      final entries = await _repository!.loadForDate(date);
      final summary = const NutritionCalculator().forDay(date, entries);
      final weeklySummary = await _repository!.loadWeeklySummary(date);
      if (!mounted || request != _request) return;
      setState(() {
        _loadedRevision = revision;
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
    final week = _weekPageFor(date);
    if (_weekController.hasClients && _weekController.page != week) {
      _weekController.jumpToPage(week);
    }
    await _load();
  }

  DateTime _offsetDate(int days) =>
      DateTime(_date.year, _date.month, _date.day + days);

  Future<void> _openDetails(MealEntry entry) async {
    if (!_canEdit) return;
    final repository = _repository;
    if (repository == null) return;
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => MealDetailsScreen.logged(
        entry: entry,
        onSave: (updated) => repository.applyCoachChanges(
            expected: {entry.id: entry}, upserts: [updated], deletes: const []),
      ),
    ));
    if (saved == true && mounted) await _load();
  }

  Future<void> _edit(MealEntry entry) async {
    if (!_canEdit) return;
    final repository = _repository;
    if (repository == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MealEntryForm(
          date: _date,
          category: entry.category,
          entry: entry,
          goals: _goals ?? _defaultMealGoals,
          onDelete: (meal) => repository.delete(meal.id),
          onSave: repository.update,
        ),
      ),
    );
    if (saved == true && mounted) {
      await _load(); // Refresh only after confirmed success.
    }
  }

  // Ask before deleting, and target the stable ID rather than the row position.
  Future<void> _delete(MealEntry entry) async {
    if (!_canEdit) return;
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
    final enabled = _canEdit;
    final localizations = MaterialLocalizations.of(context);
    final summary = _summary;
    final compact = MediaQuery.sizeOf(context).height < 560;
    final weekly = _weeklySummary;
    final groupByMeal = _chosenMealView ?? false;
    final entriesByHour = <int, List<MealEntry>>{};
    final entriesByMeal = <MealCategory, List<MealEntry>>{};
    for (final entry in _entries) {
      if (groupByMeal) {
        (entriesByMeal[entry.category] ??= []).add(entry);
      } else {
        (entriesByHour[entry.timelineHour] ??= []).add(entry);
      }
    }
    final startHour = entriesByHour.keys
        .fold(7, (start, hour) => hour < start ? hour : start);
    final heading = Theme.of(context).textTheme.headlineSmall?.copyWith(
          color: AppColors.charcoal,
          fontFamily: 'Georgia',
          fontWeight: FontWeight.w700,
          fontSize: 28,
        );

    return Scaffold(
      backgroundColor: AppColors.ivory,
      floatingActionButtonLocation: compact
          ? FloatingActionButtonLocation.endFloat
          : FloatingActionButtonLocation.centerFloat,
      floatingActionButton: enabled
          ? FloatingActionButton(
              heroTag: 'meal-log-quick-add',
              onPressed: _quickAdd,
              tooltip: 'Quick add food',
              shape: const CircleBorder(),
              foregroundColor: AppColors.gold,
              backgroundColor: AppColors.pine,
              child: const Icon(Icons.add_rounded, size: 32),
            )
          : null,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20, compact ? 8 : 24, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: FittedBox(
                        alignment: Alignment.centerLeft,
                        fit: BoxFit.scaleDown,
                        child: Text('Meal log', maxLines: 1, style: heading),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  MergeSemantics(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('By meal',
                            style: Theme.of(context).textTheme.labelMedium),
                        const SizedBox(width: 4),
                        Switch(
                          key: const ValueKey('meal-view-switch'),
                          value: groupByMeal,
                          onChanged: _busy ? null : _changeMealView,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (widget.repository == null && isMealLogPreview)
              const Text('Browser preview — meals clear on refresh.'),
            SizedBox(height: compact ? 4 : 14),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 290),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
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
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            _dateLabel(localizations),
                            maxLines: 1,
                            style: heading?.copyWith(fontSize: 24),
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
              ),
            ),
            TweenAnimationBuilder<double>(
              tween: Tween(end: _weekCollapsed ? 0.0 : 1.0),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 240),
              curve: Curves.easeInOutCubic,
              child: IgnorePointer(
                ignoring: _weekCollapsed,
                child: ExcludeSemantics(
                  excluding: _weekCollapsed,
                  child: _weekStrip(),
                ),
              ),
              builder: (_, visible, child) => ClipRect(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  heightFactor: visible,
                  child: Offstage(offstage: visible == 0, child: child),
                ),
              ),
            ),
            if (summary != null) ...[
              _MacroStrip(summary: summary, goals: _goals),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: _onTimelineScroll,
                child: ListView(
                  key: ValueKey(
                      groupByMeal ? 'meal-categories' : 'meal-timeline'),
                  padding: const EdgeInsets.only(bottom: 84),
                  // Build offscreen rows for one frame so a new photo log can be revealed.
                  cacheExtent: _revealLoggedPhoto
                      ? (24 + _entries.length) * 250.0
                      : null,
                  children: [
                    if (_loading && summary == null)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_error!),
                            TextButton(
                                onPressed: _load, child: const Text('Retry')),
                          ],
                        ),
                      ),
                    if (summary != null && groupByMeal)
                      for (final meal in _mealOrder)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Semantics(
                                header: true,
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text(categoryLabel(meal),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium),
                                ),
                              ),
                              _FoodEntries(
                                addKey: ValueKey('meal-add-${meal.name}'),
                                entries: entriesByMeal[meal] ?? const [],
                                loggedPhotoId: _loggedPhotoId,
                                loggedPhotoKey: _loggedPhotoKey,
                                onAdd: () => _searchFood(meal, null),
                                onOpen: _openDetails,
                                onEdit: _edit,
                                onDelete: _delete,
                              ),
                            ],
                          ),
                        ),
                    if (summary != null && !groupByMeal)
                      for (var hour = startHour; hour < 24; hour++)
                        _HourRow(
                          hour: hour,
                          entries: entriesByHour[hour] ?? const [],
                          loggedPhotoId: _loggedPhotoId,
                          loggedPhotoKey: _loggedPhotoKey,
                          onAdd: () => _addAt(hour),
                          onOpen: _openDetails,
                          onEdit: _edit,
                          onDelete: _delete,
                        ),
                    if (weekly != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: const Text('Weekly nutrition'),
                          children: [
                            _NutritionSection(
                              title: 'Weekly totals',
                              entryCount: weekly.entryCount,
                              calories: weekly.calories,
                              protein: weekly.protein,
                              carbs: weekly.carbs,
                              fat: weekly.fat,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _dateLabel(MaterialLocalizations localizations) {
    final today = DateTime.now();
    if (DateUtils.isSameDay(_date, today)) return 'Today';
    if (DateUtils.isSameDay(_date, DateUtils.addDaysToDate(today, -1))) {
      return 'Yesterday';
    }
    if (DateUtils.isSameDay(_date, DateUtils.addDaysToDate(today, 1))) {
      return 'Tomorrow';
    }
    return localizations.formatMediumDate(_date);
  }

  Widget _weekStrip() => Semantics(
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Previous week'): () =>
              _moveWeek(-1),
          const CustomSemanticsAction(label: 'Next week'): () => _moveWeek(1),
        },
        child: SizedBox(
          key: const ValueKey('meal-week'),
          height: 52 +
              1.3 *
                  (MediaQuery.textScalerOf(context).scale(11) +
                      MediaQuery.textScalerOf(context).scale(16)),
          child: NotificationListener<ScrollEndNotification>(
            onNotification: _onWeekScrollEnd,
            child: PageView.builder(
              controller: _weekController,
              pageSnapping: false,
              physics: _busy
                  ? const NeverScrollableScrollPhysics()
                  : const _WeekPagePhysics(),
              itemCount: _weekPageFor(_lastDate) + 1,
              itemBuilder: (_, page) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                child: Row(
                  children: [
                    for (var index = 0; index < DateTime.daysPerWeek; index++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: _dayChip(DateUtils.addDaysToDate(
                              _firstDate, page * DateTime.daysPerWeek + index)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _dayChip(DateTime day) => _WeekDay(
        key: ValueKey(day),
        day: day,
        selected: DateUtils.isSameDay(day, _date),
        onTap: _busy || day.isBefore(_firstDate) || day.isAfter(_lastDate)
            ? null
            : () => _selectDate(day),
      );
}

class _WeekPagePhysics extends PageScrollPhysics {
  const _WeekPagePhysics({super.parent});

  @override
  _WeekPagePhysics applyTo(ScrollPhysics? ancestor) =>
      _WeekPagePhysics(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
          ScrollMetrics position, double velocity) =>
      // Release position controls whether the previous or next page is selected.
      super.createBallisticSimulation(position, 0);
}

class _WeekDay extends StatelessWidget {
  const _WeekDay({
    super.key,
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
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 12),
            child: Column(
              children: [
                Expanded(
                  flex: 11,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      localizations
                          .narrowWeekdays[day.weekday % DateTime.daysPerWeek],
                      style: TextStyle(
                        color: selected ? AppColors.ivory : AppColors.sage,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  flex: 16,
                  child: FittedBox(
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
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MacroStrip extends StatelessWidget {
  const _MacroStrip({required this.summary, required this.goals});

  final DailyNutritionSummary summary;
  final NutritionGoals? goals;

  @override
  Widget build(BuildContext context) {
    final targets = goals ?? _defaultMealGoals;
    final metrics = [
      ('Calories', '🔥', summary.calories, targets.calories, AppColors.coral),
      ('Protein', 'P', summary.protein, targets.protein, AppColors.gold),
      ('Fat', 'F', summary.fat, targets.fat, AppColors.sage),
      ('Carbs', 'C', summary.carbs, targets.carbs, AppColors.pine),
    ];

    return Semantics(
      label: 'Daily nutrition',
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            for (final (label, glyph, value, target, color) in metrics)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Semantics(
                  label: '$label: ${value.toStringAsFixed(1)}'
                      '${target > 0 ? ' of ${target.round()}' : ''}',
                  excludeSemantics: true,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: color.withValues(alpha: .33)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: 30,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              SizedBox.expand(
                                child: CircularProgressIndicator(
                                  value: target > 0
                                      ? (value / target)
                                          .clamp(0.0, 1.0)
                                          .toDouble()
                                      : 0,
                                  color: color,
                                  backgroundColor: color.withValues(alpha: .17),
                                  strokeWidth: 2.8,
                                ),
                              ),
                              Text(glyph,
                                  textScaler: TextScaler.noScaling,
                                  style: TextStyle(
                                    color: color,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  )),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${value.round()}${target > 0 ? '/${target.round()}' : ''}',
                          key: ValueKey('meal-total-$label'),
                          style: const TextStyle(
                            color: AppColors.charcoal,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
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

String _hourLabel(BuildContext context, int hour) {
  final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
  final label = MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay(hour: hour, minute: 0),
    alwaysUse24HourFormat: use24Hour,
  );
  return use24Hour ? label : label.replaceFirst(':00', '');
}

class _HourRow extends StatelessWidget {
  const _HourRow({
    required this.hour,
    required this.entries,
    required this.loggedPhotoId,
    required this.loggedPhotoKey,
    required this.onAdd,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  final int hour;
  final List<MealEntry> entries;
  final String? loggedPhotoId;
  final GlobalKey loggedPhotoKey;
  final VoidCallback onAdd;
  final ValueChanged<MealEntry> onOpen;
  final ValueChanged<MealEntry> onEdit;
  final ValueChanged<MealEntry> onDelete;

  @override
  Widget build(BuildContext context) {
    final border = AppColors.sage.withValues(alpha: .22);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Stack(
        children: [
          Positioned(
            left: 84,
            top: 4,
            bottom: 3,
            child: ColoredBox(color: border, child: const SizedBox(width: 2)),
          ),
          Positioned(
            left: 81,
            top: 6,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppColors.sage.withValues(alpha: .36),
                shape: BoxShape.circle,
              ),
              child: const SizedBox.square(dimension: 8),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 76,
                child: Padding(
                  padding: const EdgeInsets.only(top: 4, right: 4),
                  child: Text(_hourLabel(context, hour),
                      style:
                          const TextStyle(color: AppColors.sage, fontSize: 13)),
                ),
              ),
              const SizedBox(width: 28),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 13),
                  child: _FoodEntries(
                    addKey: ValueKey('meal-add-$hour'),
                    entries: entries,
                    loggedPhotoId: loggedPhotoId,
                    loggedPhotoKey: loggedPhotoKey,
                    onAdd: onAdd,
                    onOpen: onOpen,
                    onEdit: onEdit,
                    onDelete: onDelete,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FoodEntries extends StatelessWidget {
  const _FoodEntries({
    required this.addKey,
    required this.entries,
    required this.loggedPhotoId,
    required this.loggedPhotoKey,
    required this.onAdd,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  final Key addKey;
  final List<MealEntry> entries;
  final String? loggedPhotoId;
  final GlobalKey loggedPhotoKey;
  final VoidCallback onAdd;
  final ValueChanged<MealEntry> onOpen;
  final ValueChanged<MealEntry> onEdit;
  final ValueChanged<MealEntry> onDelete;

  @override
  Widget build(BuildContext context) {
    final border = AppColors.sage.withValues(alpha: .22);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in entries)
          _FoodCard(
            key:
                entry.id == loggedPhotoId ? loggedPhotoKey : ValueKey(entry.id),
            highlight: entry.id == loggedPhotoId,
            entry: entry,
            border: border,
            onOpen: () => onOpen(entry),
            onEdit: () => onEdit(entry),
            onDelete: () => onDelete(entry),
          ),
        OutlinedButton(
          key: addKey,
          onPressed: onAdd,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 44),
            foregroundColor: AppColors.sage,
            backgroundColor: Colors.white,
            side: BorderSide(color: border),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
          ),
          child: const Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Icon(Icons.add_rounded, size: 20),
              Text('Add food', textAlign: TextAlign.center),
            ],
          ),
        ),
      ],
    );
  }
}

enum _FoodAction { edit, delete }

class _FoodCard extends StatelessWidget {
  const _FoodCard({
    super.key,
    required this.entry,
    required this.highlight,
    required this.border,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  final MealEntry entry;
  final bool highlight;
  final Color border;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final nutrients = const NutritionCalculator().forEntry(entry);
    final minute = entry.minute;
    final time = minute == null
        ? null
        : MaterialLocalizations.of(context)
            .formatTimeOfDay(TimeOfDay(hour: entry.hour!, minute: minute));
    final radius = BorderRadius.circular(13);
    final recipe = entry.details;
    final itemName = recipe != null && recipe.name == entry.foodName
        ? recipe.itemName(recipe.brand)
        : entry.foodName;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: highlight ? const Color(0xFFE6EFE7) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: border),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.only(left: 12, top: 6, bottom: 6),
            child: Row(
              children: [
                FoodIcon.named(
                  itemName,
                  ingredients: [
                    for (final ingredient in recipe?.ingredients ?? const [])
                      ingredient.displayName ?? ingredient.name,
                    if (recipe?.brand case final brand?) brand,
                  ],
                  size: 32,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.foodName,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text(
                        '${nutrients.calories.round()} cal · '
                        '${nutrients.protein.round()}P · ${nutrients.fat.round()}F · '
                        '${nutrients.carbs.round()}C · ${entry.servings} × ${entry.servingLabel}'
                        '${time == null ? '' : ' · $time'}'
                        '${entry.planned ? ' · Planned' : ''}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<_FoodAction>(
                  tooltip: 'Food options',
                  onSelected: (action) {
                    if (action == _FoodAction.edit) {
                      onEdit();
                    } else {
                      onDelete();
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: _FoodAction.edit, child: Text('Edit')),
                    PopupMenuItem(
                        value: _FoodAction.delete, child: Text('Delete')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
