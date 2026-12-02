import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/presentation/meal_details_screen.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_preview_card.dart';
import 'package:macro_time/features/ai_coach/widgets/coach_response_text.dart';

class MealPlanReview extends StatefulWidget {
  const MealPlanReview(
      {super.key,
      required this.plan,
      this.showActions = false,
      this.onSave,
      this.saved = false,
      this.isRevision = false,
      this.onEditSaved,
      this.additionalLoggedMeals = const [],
      this.summary,
      this.onMealSelected});
  final String? summary;
  final ValueChanged<String>? onMealSelected;
  final MealPlanPreview plan;
  final List<MealPreview> additionalLoggedMeals;
  final bool showActions;
  final VoidCallback? onSave;
  final bool saved, isRevision;
  final VoidCallback? onEditSaved;
  @override
  State<MealPlanReview> createState() => _MealPlanReviewState();
}

class _MealPlanReviewState extends State<MealPlanReview>
    with
        SingleTickerProviderStateMixin,
        AutomaticKeepAliveClientMixin<MealPlanReview> {
  late final AnimationController _reveal = AnimationController(vsync: this);
  bool _started = false;
  bool _reduceMotion = false;
  int get _duration =>
      (widget.plan.meals.length + widget.additionalLoggedMeals.length - 1) *
          400 +
      280;
  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    if (!_started) {
      _started = true;
      _startReveal();
    } else if (_reduceMotion) {
      _reveal.value = 1;
    }
  }

  void _startReveal() {
    _reveal.duration = Duration(milliseconds: _duration);
    if (_reduceMotion) {
      _reveal.value = 1;
    } else {
      _reveal.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(covariant MealPlanReview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plan.id != widget.plan.id) _startReveal();
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  Widget _card(MealPreview meal, int index, String? orderBrand) => Align(
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
            widthFactor: .85,
            child: ClipRect(
              child: AnimatedBuilder(
                  animation: _reveal,
                  builder: (context, child) {
                    final elapsed = _reveal.value * _duration - index * 400;
                    final slide = Curves.easeOutCubic
                        .transform((elapsed / 280).clamp(0.0, 1.0));
                    final fade = (elapsed / 150).clamp(0.0, 1.0);
                    return IgnorePointer(
                        ignoring: slide < 1,
                        child: ExcludeSemantics(
                            excluding: fade == 0,
                            child: Opacity(
                                opacity: fade,
                                child: FractionalTranslation(
                                    key: ValueKey('meal-reveal-${meal.id}'),
                                    translation: Offset(slide - 1, 0),
                                    child: child))));
                  },
                  child: MealPreviewCard(
                      meal: meal,
                      orderBrand: orderBrand,
                      onTap: () {
                        if (widget.plan.meals.contains(meal)) {
                          widget.onMealSelected?.call(meal.id);
                        }
                        FocusScope.of(context).unfocus();
                        Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => MealDetailsScreen(meal: meal)));
                      })),
            )),
      );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final plan = widget.plan;
    String macros(Map<String, double> values) {
      final calories = MaterialLocalizations.of(context)
          .formatDecimal(values['calories']!.round());
      return '$calories cal · ${numberLabel(values['protein']!)}P · ${numberLabel(values['carbs']!)}C · ${numberLabel(values['fat']!)}F';
    }

    final dates = plan.meals.map((meal) => meal.date).toSet().toList()
      ..sort((a, b) => a == null
          ? (b == null ? 0 : 1)
          : b == null
              ? -1
              : a.compareTo(b));
    final additionalByAnchor = <String, List<MealPreview>>{};
    for (final item in widget.additionalLoggedMeals) {
      final anchor = plan.meals
          .where(
              (meal) => meal.loggedEntryId != null && meal.sharesMealTime(item))
          .lastOrNull;
      if (anchor != null &&
          !plan.meals.any((meal) => meal.loggedEntryId == item.loggedEntryId)) {
        additionalByAnchor.putIfAbsent(anchor.id, () => []).add(item);
      }
    }
    final orderedMeals = [
      for (final date in dates)
        for (final meal in plan.meals.where((meal) => meal.date == date)) ...[
          meal,
          ...?additionalByAnchor[meal.id]
        ],
    ];
    final totals = MealPlanPreview.totalsFor(orderedMeals);
    final branded = orderedMeals.where((meal) => meal.brand != null).toList();
    return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.summary?.isNotEmpty ?? false) ...[
              CoachResponseText(widget.summary!),
              const SizedBox(height: 12),
            ],
            Text(widget.saved ? 'Saved meal plan' : 'Your meal preview',
                style: AppFonts.sectionHeading),
            Text(widget.saved
                ? 'Saved to Meal Log'
                : widget.summary == null
                    ? 'Estimated nutrition · Review only, nothing saved'
                    : 'Estimated nutrition · Review this draft before using it'),
            const SizedBox(height: 8),
            Text(
                plan.temporaryGoals
                    ? 'Daily target · Temporary default'
                    : 'Daily target',
                style: AppFonts.body.copyWith(fontSize: 12)),
            Text(macros(plan.goals.toJson()),
                key: const ValueKey('plan-target-macros'),
                style: AppFonts.body.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.pine)),
            const SizedBox(height: 4),
            Text(dates.length > 1 ? 'Planned total' : 'Planned',
                style: AppFonts.body.copyWith(fontSize: 12)),
            Text(macros(totals),
                key: const ValueKey('plan-total-macros'),
                style: AppFonts.body.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.pine)),
            for (final date in dates) ...[
              Padding(
                  padding: const EdgeInsets.only(top: 16, bottom: 4),
                  child: Semantics(
                      header: true,
                      child: Text(
                          date == null
                              ? 'Meal ideas'
                              : MaterialLocalizations.of(context)
                                  .formatFullDate(date),
                          style: AppFonts.body))),
              for (final meal
                  in orderedMeals.where((meal) => meal.date == date))
                _card(
                  meal,
                  orderedMeals.indexOf(meal),
                  meal.source == null
                      ? null
                      : branded
                          .where((item) =>
                              item.sharesMealTime(meal) &&
                              meal.itemName(item.brand) != meal.name)
                          .firstOrNull
                          ?.brand,
                ),
            ],
            if (widget.showActions)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.saved)
                        OutlinedButton(
                            onPressed: widget.onEditSaved,
                            child: const Text('Adjust Saved Plan'))
                      else
                        FilledButton(
                            onPressed: widget.onSave,
                            child: Text(widget.isRevision
                                ? 'Save Changes'
                                : 'Save Meal Plan')),
                      if (!widget.saved) ...[
                        const SizedBox(height: 8),
                        Text('Adjust this plan anytime using the chat.',
                            style: AppFonts.body
                                .copyWith(fontSize: 12, color: AppColors.sage)),
                      ],
                    ]),
              ),
          ],
        ));
  }
}
