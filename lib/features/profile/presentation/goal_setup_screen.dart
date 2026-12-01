import 'package:flutter/cupertino.dart'
    show CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_coach_client.dart';
import 'package:macro_time/features/profile/models/nutrition_goal_assessment.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';
import 'package:macro_time/features/profile/presentation/goal_setup_chat.dart';
import 'package:macro_time/features/profile/presentation/goal_number_picker.dart';
import 'package:macro_time/features/profile/presentation/nutrition_goals_card.dart';

enum _Question {
  birthDate('Date of birth', 'When were you born?',
      'This estimator is for adults 19 and older, outside pregnancy and breastfeeding.'),
  equation('Calculation', 'Which calculation should I use?',
      'The energy equations were developed using female and male reference groups. Choose the one you want us to use.'),
  height(
      'Height', 'How tall are you?', 'Choose whichever units you know best.'),
  weight('Current weight', 'What is your current weight?',
      'Use a recent measurement.'),
  goal('Goal', 'What are you working toward?',
      'Choose the goal you want your daily targets to support.'),
  target('Target weight', 'What weight are you aiming for?',
      'This helps check your goal direction. MacroTime uses a modest starting adjustment and no deadline.'),
  workouts('Workouts', 'How many days do you usually work out each week?',
      'Use a typical week, including the kinds of exercise you do regularly.'),
  activity('Activity', 'How active is your typical day overall?',
      'Consider workouts, walking, and how much you move at work or school.');

  const _Question(this.title, this.prompt, this.hint);
  final String title, prompt, hint;
}

class GoalSetupScreen extends StatefulWidget {
  const GoalSetupScreen({
    super.key,
    this.initial,
    this.coach,
    required this.save,
  });
  final NutritionGoalAssessment? initial;
  final CoachClient? coach;
  final Future<void> Function(NutritionGoalAssessment) save;

  @override
  State<GoalSetupScreen> createState() => _GoalSetupScreenState();
}

class _GoalSetupScreenState extends State<GoalSetupScreen> {
  final _scroll = ScrollController();
  late final CoachClient _coach = widget.coach ?? FirebaseCoachClient();
  final _values = <_Question, Object>{};

  int _index = 0;
  String? _error;
  bool _metric = false,
      _review = false,
      _editingReview = false,
      _saving = false;
  bool _helpOpen = false;

  List<_Question> get _questions => [
        for (final question in _Question.values)
          if (question != _Question.target ||
              (_values[_Question.goal] != null &&
                  _values[_Question.goal] != WeightGoal.maintain))
            question,
      ];

  _Question get _question => _questions[_index];

  @override
  void initState() {
    super.initState();
    if (widget.initial case final prior?) {
      _metric = prior.metric;
      _values.addAll({
        if (prior.birthDate case final day?) _Question.birthDate: day,
        _Question.equation: prior.equation,
        _Question.height: prior.heightCm,
        _Question.weight: prior.weightKg,
        _Question.goal: prior.goal,
        _Question.target: prior.targetKg,
        _Question.workouts: prior.workoutsPerWeek,
        _Question.activity: prior.activity,
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String _number(double n) =>
      n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(1);

  String _weight(double kg) => _metric
      ? '${_number(kg)} kg'
      : '${_number(kg / NutritionGoalAssessment.kilogramsPerPound)} lb';

  (int, int) _feetAndInches(double cm) {
    final inches = (cm / NutritionGoalAssessment.centimetersPerInch).round();
    return (inches ~/ 12, inches % 12);
  }

  Future<void> _pickNumber(_Question question) async {
    final current = _values[question];
    final (unit, partUnit, parts, factor, minimum, maximum, fallback) =
        switch (question) {
      _Question.workouts => ('Days per week', null, 1, 1.0, 0, 7, 3),
      _Question.height when !_metric => (
          'Feet',
          'Inches',
          12,
          NutritionGoalAssessment.centimetersPerInch,
          100,
          250,
          170
        ),
      _Question.height => ('cm', 'Tenths', 10, 0.1, 100, 250, 170),
      _ => (
          _metric ? 'kg' : 'lb',
          'Tenths',
          10,
          _metric ? 0.1 : NutritionGoalAssessment.kilogramsPerPound / 10,
          30,
          350,
          _values[_Question.weight] as num? ?? 75
        ),
    };
    final first = (minimum / factor - 1e-9).ceil();
    final last = (maximum / factor + 1e-9).floor();
    final initial =
        (((current as num?) ?? fallback) / factor).round().clamp(first, last);
    final selected = await showGoalNumberPicker(
      context,
      title: question.title,
      unit: unit,
      partUnit: partUnit,
      partsPerUnit: parts,
      minimum: first,
      maximum: last,
      initial: initial,
    );
    if (!mounted || selected == null) return;
    if (question == _Question.workouts) {
      _select(selected);
    } else if (current == null || selected != initial) {
      _select(
          (selected * factor).clamp(minimum.toDouble(), maximum.toDouble()));
    }
  }

  Future<void> _pickBirthDate() async {
    FocusScope.of(context).unfocus();
    final today = DateTime.now();
    final earliest = DateTime(today.year - 121, today.month, today.day + 1);
    final adultYear = today.year - 19;
    final latest = DateTime(adultYear, today.month,
        today.day.clamp(1, DateUtils.getDaysInMonth(adultYear, today.month)));
    final defaultYear = today.year - (widget.initial?.age ?? 30);
    final defaultDay = DateTime(defaultYear, today.month,
        today.day.clamp(1, DateUtils.getDaysInMonth(defaultYear, today.month)));
    var day = _values[_Question.birthDate] as DateTime? ?? defaultDay;
    if (day.isBefore(earliest)) day = earliest;
    if (day.isAfter(latest)) day = latest;
    final choice = await showModalBottomSheet<DateTime>(
      context: context,
      backgroundColor: AppColors.ivory,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Date of birth',
                  style: Theme.of(context).textTheme.titleLarge),
              SizedBox(
                height: 150,
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.date,
                  initialDateTime: day,
                  minimumDate: earliest,
                  maximumDate: latest,
                  minimumYear: earliest.year,
                  maximumYear: latest.year,
                  onDateTimeChanged: (picked) => day = picked,
                ),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, day),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && choice != null) _select(choice);
  }

  void _setMetric(bool metric) {
    if (_metric == metric) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _metric = metric;
      _error = null;
    });
  }

  void _select(Object value) => setState(() {
        if (_question == _Question.goal && _values[_question] != value) {
          _values.remove(_Question.target);
        }
        _values[_question] = value;
        _error = null;
      });

  void _navigate({int? index, bool review = false}) {
    FocusScope.of(context).unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      if (index != null) _index = index;
      _review = review;
      _error = null;
      _helpOpen = false;
    });
  }

  void _next() {
    final question = _question;
    FocusManager.instance.primaryFocus?.unfocus();
    final value = _values[question];
    final error = switch ((question, value)) {
      (_Question.birthDate, final DateTime birthday) => switch (
            NutritionGoalAssessment.ageOn(birthday, DateTime.now())) {
          >= 19 && <= 120 => null,
          _ => 'Choose a date of birth for an age from 19 to 120.',
        },
      (_Question.birthDate, _) => 'Choose your date of birth.',
      (_Question.height, final double height)
          when height >= 100 && height <= 250 =>
        null,
      (_Question.height, _) =>
        'Choose a height between 100 and 250 cm (about 3 ft 4 in to 8 ft 2 in).',
      (_Question.weight || _Question.target, final double weight)
          when weight >= 30 && weight <= 350 =>
        null,
      (_Question.weight || _Question.target, _) =>
        'Choose a weight from 30 to 350 kg (about 66 to 772 lb).',
      (_, null) => 'Choose an answer to continue.',
      _ => null,
    };
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    _values[question] = value!;
    if (_editingReview && _questions.every(_values.containsKey) ||
        _index == _questions.length - 1) {
      _editingReview = false;
      _navigate(review: true);
    } else {
      _navigate(index: _index + 1);
    }
  }

  NutritionGoalAssessment get _assessment => NutritionGoalAssessment(
        age: NutritionGoalAssessment.ageOn(
            _values[_Question.birthDate] as DateTime, DateTime.now()),
        birthDate: _values[_Question.birthDate] as DateTime,
        equation: _values[_Question.equation] as EnergyEquation,
        heightCm: _values[_Question.height] as double,
        weightKg: _values[_Question.weight] as double,
        goal: _values[_Question.goal] as WeightGoal,
        targetKg: (_values[_Question.goal] == WeightGoal.maintain
            ? _values[_Question.weight]
            : _values[_Question.target]) as double,
        workoutsPerWeek: _values[_Question.workouts] as int,
        activity: _values[_Question.activity] as DailyActivity,
        metric: _metric,
      );

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.save(_assessment);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save your goals. Try again.';
      });
    }
  }

  String _label(_Question q) => switch (q) {
        _Question.birthDate => MaterialLocalizations.of(context)
            .formatFullDate(_values[q] as DateTime),
        _Question.equation => _values[q] == EnergyEquation.female
            ? 'Female equation'
            : 'Male equation',
        _Question.height => _metric
            ? '${_number(_values[q] as double)} cm'
            : switch (_feetAndInches(_values[q] as double)) {
                (final ft, final inches) => '$ft ft $inches in',
              },
        _Question.weight || _Question.target => _weight(_values[q] as double),
        _Question.goal => (_values[q] as WeightGoal).label,
        _Question.workouts => '${_values[q]} days per week',
        _Question.activity => (_values[q] as DailyActivity).label,
      };

  @override
  Widget build(BuildContext context) {
    NutritionGoals? estimate;
    String? invalid;
    if (_review) {
      try {
        estimate = _assessment.calculate();
      } on ArgumentError catch (error) {
        invalid = error.message as String;
      }
    }
    final question = _question;
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(
        title: const Text('Set nutrition goals'),
        leading: IconButton(
          tooltip: _index == 0 && !_review ? 'Close' : 'Previous question',
          icon: Icon(_index == 0 && !_review ? Icons.close : Icons.arrow_back),
          onPressed: _saving
              ? null
              : () {
                  if (_review) {
                    _navigate(index: _questions.length - 1);
                  } else if (_editingReview &&
                      _questions.every(_values.containsKey)) {
                    _editingReview = false;
                    _navigate(review: true);
                  } else if (_index > 0) {
                    _navigate(index: _index - 1);
                  } else {
                    Navigator.of(context).pop();
                  }
                },
        ),
      ),
      body: SafeArea(
        child: ListView(
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          children: [
            if (_review) ...[
              const GoalChatBubble(
                  'Here are your estimated daily goals. Review your answers before saving.'),
              const SizedBox(height: 16),
              if (estimate != null)
                NutritionGoalsCard(
                    goals: estimate,
                    caption: 'Starting targets based on your answers.')
              else
                Text(invalid!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 18),
              Text('Your answers',
                  style: Theme.of(context).textTheme.titleLarge),
              for (final (index, item) in _questions.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.title),
                  subtitle: Text(_label(item)),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: _saving
                      ? null
                      : () {
                          _editingReview = true;
                          _navigate(index: index);
                        },
                ),
            ] else ...[
              Text('Question ${_index + 1} of ${_questions.length}',
                  style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: (_index + 1) / _questions.length,
                borderRadius: BorderRadius.circular(6),
              ),
              const SizedBox(height: 18),
              if (_index > 0 &&
                  _values.containsKey(_questions[_index - 1])) ...[
                GoalChatBubble(_label(_questions[_index - 1]), reply: true),
                const SizedBox(height: 14),
              ],
              const Row(children: [
                Icon(Icons.auto_awesome, size: 19, color: AppColors.pine),
                SizedBox(width: 8),
                Text('AI Coach', style: AppFonts.body),
              ]),
              const SizedBox(height: 8),
              GoalChatBubble(question.prompt),
              const SizedBox(height: 5),
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 3, 12, 12),
                child: Text(question.hint,
                    style: Theme.of(context).textTheme.bodyMedium),
              ),
              _input(question),
              const SizedBox(height: 12),
              if (_helpOpen)
                GoalSetupChat(
                  key: ValueKey(question),
                  client: _coach,
                  topic: question.prompt,
                  options: question == _Question.activity
                      ? {
                          for (final item in DailyActivity.values)
                            item.name: item.label
                        }
                      : const {},
                  onUseOption: question == _Question.activity
                      ? (value) => _select(DailyActivity.values.byName(value))
                      : null,
                )
              else
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _helpOpen = true),
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: const Text('Ask AI Coach'),
                  ),
                ),
            ],
            if (_error case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(message,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: FilledButton(
            style:
                FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _saving || (_review && estimate == null)
                ? null
                : _review
                    ? _save
                    : _next,
            child: Text(_saving
                ? 'Saving…'
                : _review
                    ? 'Save goals'
                    : 'Continue'),
          ),
        ),
      ),
    );
  }

  Widget _input(_Question question) => switch (question) {
        _Question.birthDate || _Question.workouts => _numberButton(question),
        _Question.height || _Question.weight || _Question.target => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('US units')),
                  ButtonSegment(value: true, label: Text('Metric')),
                ],
                selected: {_metric},
                onSelectionChanged: (value) => _setMetric(value.single),
              ),
              const SizedBox(height: 12),
              _numberButton(question),
            ],
          ),
        _Question.equation => _choices([
            (EnergyEquation.female, 'Female equation', null),
            (EnergyEquation.male, 'Male equation', null),
          ]),
        _Question.goal => _choices([
            for (final goal in WeightGoal.values) (goal, goal.label, null),
          ]),
        _Question.activity => _choices([
            for (final activity in DailyActivity.values)
              (activity, activity.label, activity.description),
          ]),
      };

  Widget _numberButton(_Question question) => OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: Colors.white,
          minimumSize: const Size.fromHeight(52),
        ),
        onPressed: question == _Question.birthDate
            ? _pickBirthDate
            : () => _pickNumber(question),
        child: Row(
          children: [
            Expanded(
              child: Text(_values.containsKey(question)
                  ? _label(question)
                  : 'Select ${question.title.toLowerCase()}'),
            ),
            const Icon(Icons.unfold_more),
          ],
        ),
      );

  Widget _choices(List<(Object, String, String?)> options) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (value, label, description) in options)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Semantics(
                selected: _values[_question] == value,
                child: OutlinedButton(
                  style: _values[_question] == value
                      ? OutlinedButton.styleFrom(
                          backgroundColor: AppColors.pine,
                          foregroundColor: Colors.white)
                      : OutlinedButton.styleFrom(backgroundColor: Colors.white),
                  onPressed: () => _select(value),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          if (description != null) Text(description),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
}
