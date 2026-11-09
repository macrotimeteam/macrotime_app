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
    this.onOpenKitchen,
    this.initialDate,
  });
  final DashboardRepository repository;
  final VoidCallback? onOpenMealLog;
  final VoidCallback? onOpenCoach;
  final VoidCallback? onOpenKitchen;
  final DateTime? initialDate;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  static final _firstDate = DateTime(2020);
  static final _lastDate = DateTime(2100);

  late DateTime _date;
  DashboardSummary? _summary;
  DashboardPreview _preview = DashboardPreview.sample;
  bool _loading = true;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    final now = widget.initialDate ?? DateTime.now();
    _date = DateTime(now.year, now.month, now.day);
    _load();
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
    setState(() => _preview = DashboardPreview.sample);
    await _load();
  }

  String _label(DateTime date) =>
      MaterialLocalizations.of(context).formatMediumDate(date);

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final waiting = _loading || _preview == DashboardPreview.loading;
    final failed = _failed || _preview == DashboardPreview.unavailable;
    final empty = _preview == DashboardPreview.empty;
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
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Dashboard',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.sage,
                            ),
                          ),
                        ),
                        PopupMenuButton<DashboardPreview>(
                          tooltip: 'Preview states',
                          icon: const Icon(
                            Icons.tune_rounded,
                            color: AppColors.pine,
                          ),
                          initialValue: _preview,
                          onSelected: (value) =>
                              setState(() => _preview = value),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: DashboardPreview.sample,
                              child: Text('Sample day'),
                            ),
                            PopupMenuItem(
                              value: DashboardPreview.empty,
                              child: Text('Empty day'),
                            ),
                            PopupMenuItem(
                              value: DashboardPreview.unavailable,
                              child: Text('Unavailable data'),
                            ),
                            PopupMenuItem(
                              value: DashboardPreview.loading,
                              child: Text('Loading state'),
                            ),
                          ],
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
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.pine.withValues(alpha: .06),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'ON-DEVICE PREVIEW · SAMPLE DATA',
                        style: TextStyle(
                          fontSize: 10,
                          letterSpacing: .8,
                          fontWeight: FontWeight.w700,
                          color: AppColors.pine,
                        ),
                      ),
                    ),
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
                      SummaryCard(
                        child: Column(
                          children: [
                            const SizedBox(height: 16),
                            const CircularProgressIndicator(
                              semanticsLabel: 'Loading dashboard',
                            ),
                            const SizedBox(height: 20),
                            const Text('Gathering your day…'),
                            if (_preview == DashboardPreview.loading)
                              TextButton(
                                onPressed: _refresh,
                                child: const Text('Show sample day'),
                              ),
                            const SizedBox(height: 16),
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
                    else if (empty)
                      _stateCard(
                        Icons.wb_sunny_outlined,
                        'A fresh start',
                        'No meals logged for this day. Your summary will appear when meals are available.',
                        'Explore Meal Log',
                        widget.onOpenMealLog,
                      )
                    else if (summary != null) ...[
                      EnergyCard(energy: summary.energy),
                      const SizedBox(height: 14),
                      MacroCard(macros: summary.macros),
                      const SizedBox(height: 26),
                      _heading(
                        'On your plate',
                        '${summary.meals.length} sample meals',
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
                      _heading(
                        'The bigger picture',
                        '7 days ending ${_label(_date)}',
                      ),
                      const SizedBox(height: 12),
                      _week(summary.week),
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
                    const Text(
                      'A local testing space. Sample goals are illustrative, not personal recommendations. '
                      'Other tabs are team placeholders. Nothing here is sent to Firebase.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: AppColors.sage,
                      ),
                    ),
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

  Widget _meal(MealSummary meal, int index) => Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 12),
          key: ValueKey('${_date.toIso8601String()}-$index'),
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

  Widget _week(List<DayActivity> week) {
    final max = week.fold<int>(
      1,
      (value, day) => (day.calories ?? 0) > value ? day.calories! : value,
    );
    final largeText = MediaQuery.textScalerOf(context).scale(12) > 18;
    return SummaryCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Daily calories',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 22),
          if (largeText)
            for (final day in week)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text('${_label(day.date)}: ${day.calories ?? '—'} kcal'),
              )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final day in week)
                  Expanded(
                    child: Semantics(
                      label:
                          '${_label(day.date)}, ${day.calories ?? 'unknown'} calories',
                      child: ExcludeSemantics(
                        child: Column(
                          children: [
                            SizedBox(
                              height: 86,
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: Container(
                                  width: 18,
                                  height: day.calories == null
                                      ? 3
                                      : 86 * day.calories! / max,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(6),
                                    color: DateUtils.isSameDay(day.date, _date)
                                        ? AppColors.pine
                                        : AppColors.pine.withValues(alpha: .18),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              [
                                'M',
                                'T',
                                'W',
                                'T',
                                'F',
                                'S',
                                'S',
                              ][day.date.weekday - 1],
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.sage,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 16),
          const Text(
            'Every day adds to the picture.',
            style: TextStyle(color: AppColors.sage, fontSize: 12),
          ),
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
