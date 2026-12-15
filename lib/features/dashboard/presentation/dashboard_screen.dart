import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/dashboard/models/dashboard_summary.dart';
import 'package:macro_time/features/dashboard/repositories/dashboard_repository.dart';
import 'package:macro_time/features/dashboard/widgets/summary_card.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    this.repository = const SampleDashboardRepository(),
    this.onOpenMealLog,
    this.onOpenCoach,
    this.onOpenProfile,
    this.onOpenKitchen,
    this.onMarkMealEaten,
    this.initialDate,
    this.active = true,
    this.goalsRevision = 0,
  });
  final DashboardRepository repository;
  final VoidCallback? onOpenMealLog;
  final VoidCallback? onOpenCoach;
  final VoidCallback? onOpenKitchen;
  final Future<void> Function(String entryId)? onMarkMealEaten;
  final DateTime? initialDate;
  final VoidCallback? onOpenProfile;
  final bool active;
  final int goalsRevision;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  static final _firstDate = DateTime(2020);
  static final _lastDate = DateTime(2100);

  late DateTime _date;
  DashboardSummary? _summary;
  bool _loading = true;
  bool _failed = false;
  String? _mealBeingMarked;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    final now = widget.initialDate ?? DateTime.now();
    _date = DateTime(now.year, now.month, now.day);
    _load();
  }

  @override
  void didUpdateWidget(covariant DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final becameActive = widget.active && !oldWidget.active;
    final repositoryChanged = widget.repository != oldWidget.repository;
    if (becameActive ||
        repositoryChanged ||
        (widget.active && widget.goalsRevision != oldWidget.goalsRevision)) {
      _load();
    }
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final summary = await widget.repository.load(_date);
      if (!mounted || request != _request) return;
      setState(() {
        _summary = summary;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  void _selectDate(DateTime value) {
    setState(() => _date = DateTime(value.year, value.month, value.day));
    _load();
  }

  Future<void> _pickDate() async {
    final chosen = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: _firstDate,
      lastDate: _lastDate,
    );
    if (chosen != null && mounted) _selectDate(chosen);
  }

  Future<void> _refresh() async {
    await _load();
  }

  Future<void> _markEaten(String id, Future<void> Function(String) save) async {
    if (_mealBeingMarked != null) return;
    setState(() => _mealBeingMarked = id);
    try {
      await save(id);
      if (!mounted) return;
      await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Could not mark the meal as eaten. Try again.'),
      ));
    } finally {
      if (mounted) setState(() => _mealBeingMarked = null);
    }
  }

  String _label(DateTime date) =>
      MaterialLocalizations.of(context).formatMediumDate(date);

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final waiting = _loading;
    final failed = _failed;
    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Dashboard',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.sage,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Semantics(
                      header: true,
                      child: const Text(
                        'Make room\nfor a good day.',
                        style: TextStyle(
                          fontSize: 32,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1.1,
                          color: AppColors.pine,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Your nutrition, at a glance.',
                      style: TextStyle(color: AppColors.sage),
                    ),
                    const SizedBox(height: 16),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Previous day',
                          onPressed: _date.isAfter(_firstDate)
                              ? () => _selectDate(
                                    DateTime(
                                      _date.year,
                                      _date.month,
                                      _date.day - 1,
                                    ),
                                  )
                              : null,
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Expanded(
                          child: TextButton.icon(
                            onPressed: _pickDate,
                            icon: const Icon(
                              Icons.calendar_today_outlined,
                              size: 16,
                            ),
                            label: Text(
                              _label(_date),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Next day',
                          onPressed: _date.isBefore(_lastDate)
                              ? () => _selectDate(
                                    DateTime(
                                      _date.year,
                                      _date.month,
                                      _date.day + 1,
                                    ),
                                  )
                              : null,
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                    Align(
                      alignment: Alignment.center,
                      child: TextButton(
                        onPressed: () => _selectDate(DateTime.now()),
                        child: const Text('Back to today'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (waiting)
                      const SummaryCard(
                        child: Column(
                          children: [
                            SizedBox(height: 16),
                            CircularProgressIndicator(
                              semanticsLabel: 'Loading dashboard',
                            ),
                            SizedBox(height: 20),
                            Text('Gathering your day…'),
                            SizedBox(height: 16),
                          ],
                        ),
                      )
                    else if (failed)
                      _stateCard(
                        Icons.cloud_off_outlined,
                        'Your day is unavailable',
                        'We couldn’t load this summary. Your data hasn’t been changed.',
                        'Try again',
                        _refresh,
                      )
                    else if (summary != null) ...[
                      EnergyCard(energy: summary.energy),
                      if (summary.energy.goal == null) ...[
                        SummaryCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Your logged totals are available. '
                                'Set nutrition goals to see remaining amounts.',
                              ),
                              const SizedBox(height: 12),
                              TextButton(
                                onPressed: widget.onOpenProfile,
                                child: const Text('Set nutrition goals'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      const SizedBox(height: 14),
                      MacroCard(macros: summary.macros),
                      const SizedBox(height: 26),
                      _heading(
                        'On your plate',
                        '${summary.meals.length} logged meals',
                      ),
                      const SizedBox(height: 12),
                      if (summary.meals.isEmpty)
                        const SummaryCard(
                          child: Text('No meals logged for this day.'),
                        )
                      else
                        SummaryCard(
                          child: Column(
                            children: [
                              for (var i = 0;
                                  i < summary.meals.length;
                                  i++) ...[
                                if (i > 0) const Divider(height: 24),
                                _meal(summary.meals[i], i),
                              ],
                            ],
                          ),
                        ),
                      const SizedBox(height: 26),
                      if (summary.plannedMeals.isNotEmpty) ...[
                        const SizedBox(height: 26),
                        _heading(
                          'Planned meals',
                          'Not included in consumed totals',
                        ),
                        const SizedBox(height: 12),
                        SummaryCard(
                          child: Column(
                            children: [
                              for (var i = 0;
                                  i < summary.plannedMeals.length;
                                  i++) ...[
                                if (i > 0) const Divider(height: 24),
                                _plannedMeal(
                                  summary.plannedMeals[i],
                                  summary.meals.length + i,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      _heading(
                        'The bigger picture',
                        summary.week.isEmpty
                            ? 'No days to show'
                            : '${_label(summary.week.first.date)} – ${_label(summary.week.last.date)}',
                      ),
                      const SizedBox(height: 12),
                      _week(summary.week, summary.energy.goal),
                    ],
                    const SizedBox(height: 26),
                    _heading('Keep your day moving', 'Explore your workspace'),
                    const SizedBox(height: 12),
                    _action(
                      'Meal Log',
                      'See your meals in one place',
                      Icons.restaurant_outlined,
                      widget.onOpenMealLog,
                    ),
                    const SizedBox(height: 10),
                    _action(
                      'AI Coach',
                      'Make space for your next plan',
                      Icons.auto_awesome_outlined,
                      widget.onOpenCoach,
                    ),
                    const SizedBox(height: 10),
                    _action(
                      'Kitchen',
                      'Start with what you have',
                      Icons.kitchen_outlined,
                      widget.onOpenKitchen,
                    ),
                    const SizedBox(height: 22),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(String title, String detail) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 5),
          Text(detail,
              style: const TextStyle(color: AppColors.sage, fontSize: 12)),
        ],
      );

  Widget _stateCard(
    IconData icon,
    String title,
    String body,
    String action,
    VoidCallback? onTap,
  ) =>
      SummaryCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: AppColors.sage, size: 32),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 22),
            ),
            const SizedBox(height: 10),
            Text(body),
            const SizedBox(height: 16),
            TextButton(onPressed: onTap, child: Text(action)),
          ],
        ),
      );

  Widget _plannedMeal(MealSummary meal, int index) {
    final id = meal.entryId;
    final save = widget.onMarkMealEaten;
    return Column(
      key: id == null ? null : ValueKey(id),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _meal(meal, index),
        if (id != null && save != null)
          TextButton.icon(
            onPressed:
                _mealBeingMarked == null ? () => _markEaten(id, save) : null,
            icon: const Icon(Icons.check),
            label: Text(_mealBeingMarked == id ? 'Saving…' : 'Mark as eaten'),
          ),
      ],
    );
  }

  Widget _meal(MealSummary meal, int index) => Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 12),
          key: ValueKey(meal.entryId ?? '${_date.toIso8601String()}-$index'),
          title: Text(
            meal.name,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(
              '${meal.time} · ${meal.calories ?? '—'} kcal',
              style: const TextStyle(fontSize: 12, color: AppColors.sage),
            ),
          ),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    meal.portion,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(meal.description),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _week(List<DayActivity> week, int? calorieGoal) {
    final max = week.fold<int>(
      calorieGoal != null && calorieGoal > 0 ? calorieGoal : 1,
      (value, day) {
        final total = (day.calories ?? 0) + day.plannedCalories;
        return total > value ? total : value;
      },
    );
    final largeText = MediaQuery.textScalerOf(context).scale(12) > 18;
    String describe(DayActivity day) =>
        '${_label(day.date)}, ${day.calories ?? 'unknown'} kcal logged, '
        '${day.plannedCalories} kcal planned';
    return SummaryCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Daily calories',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          if (calorieGoal != null) Text('Daily target · $calorieGoal kcal'),
          const SizedBox(height: 12),
          if (largeText)
            for (final day in week)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(describe(day)),
              )
          else ...[
            SizedBox(
              height: 86,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (calorieGoal != null && calorieGoal > 0)
                    Align(
                      alignment: Alignment(0, 1 - 2 * calorieGoal / max),
                      child: Divider(height: 1, color: AppColors.sage),
                    ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final day in week)
                  Expanded(
                          child: Tooltip(
                            message: describe(day),
                            child: Semantics(
                              label: describe(day),
                              selected: DateUtils.isSameDay(day.date, _date),
                        child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                                  if (day.plannedCalories > 0)
                                    Container(
                                      width: 18,
                                      height: 85 * day.plannedCalories / max,
                                      color: AppColors.gold,
                                    ),
                                  Container(
                                  width: 18,
                                  height: day.calories == null
                                        ? 2
                                        : 85 * day.calories! / max,
                                    color: AppColors.pine,
                                  ),
                                ],
                              ),
                                  ),
                                ),
                        ),
                    ],
                  ),
                ],
                              ),
                            ),
            const SizedBox(height: 6),
            Row(
              children: [
                for (final day in week)
                  Expanded(
                    child: Text(
                      const [
                                'M',
                                'T',
                                'W',
                                'T',
                                'F',
                                'S',
                                'S',
                              ][day.date.weekday - 1],
                      textAlign: TextAlign.center,
                      style: TextStyle(
                                fontSize: 11,
                        color: AppColors.pine,
                        fontWeight: DateUtils.isSameDay(day.date, _date)
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                _WeekLegend('Logged', AppColors.pine),
                _WeekLegend('Planned', AppColors.gold),
              ],
          ),
          ],
        ],
      ),
    );
  }

  Widget _action(
    String title,
    String subtitle,
    IconData icon,
    VoidCallback? onTap,
  ) =>
      Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          leading: Icon(icon, color: AppColors.pine),
          title:
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(
            subtitle,
            style: const TextStyle(fontSize: 12, color: AppColors.sage),
          ),
          trailing: const Icon(
            Icons.arrow_forward_rounded,
            size: 18,
            color: AppColors.pine,
          ),
          onTap: onTap,
        ),
      );
}

class _WeekLegend extends StatelessWidget {
  const _WeekLegend(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.square_rounded, size: 12, color: color),
          const SizedBox(width: 6),
          Text(label),
        ],
      );
}
