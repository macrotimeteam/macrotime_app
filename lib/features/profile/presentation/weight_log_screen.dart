import 'package:flutter/material.dart';
import 'package:macro_time/features/profile/data/daily_tracking_repository.dart';
import 'package:macro_time/features/profile/models/nutrition_goal_assessment.dart';

class WeightLogScreen extends StatefulWidget {
  const WeightLogScreen({super.key, this.repository});
  final DailyTrackingRepository? repository;

  @override
  State<WeightLogScreen> createState() => _WeightLogScreenState();
}

class _WeightLogScreenState extends State<WeightLogScreen> {
  DailyTrackingRepository get _repository =>
      widget.repository ?? DailyTrackingRepository.instance;
  final _weight = TextEditingController();
  final _form = GlobalKey<FormState>();
  final _today = DateUtils.dateOnly(DateTime.now());
  late DateTime _date = _today;
  Map<DateTime, double> _history = {};
  bool _metric = false;
  bool _loading = true;
  bool _loadFailed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _weight.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final history = await _repository.loadWeights();
      if (!mounted) return;
      setState(() {
        _history = history;
        _loading = false;
      });
      _selectDate(_date);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  double? get _amount =>
      double.tryParse(_weight.text.trim().replaceAll(',', '.'));

  String _format(double kilograms) {
    final value = _metric
        ? kilograms
        : kilograms / NutritionGoalAssessment.kilogramsPerPound;
    return value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  void _selectDate(DateTime day) {
    final kilograms = _history[day];
    _form.currentState?.reset();
    setState(() {
      _date = day;
      _weight.text = kilograms == null ? '' : _format(kilograms);
    });
  }

  void _selectUnit(bool metric) {
    final amount = _amount;
    final kilograms = amount == null || _metric
        ? amount
        : amount * NutritionGoalAssessment.kilogramsPerPound;
    setState(() {
      _metric = metric;
      if (kilograms != null && kilograms.isFinite) {
        _weight.text = _format(kilograms);
      }
    });
  }

  Future<void> _pickDate() async {
    final day = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: _today,
    );
    if (day != null && mounted) _selectDate(day);
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final kilograms = _metric
        ? _amount!
        : _amount! * NutritionGoalAssessment.kilogramsPerPound;
    final day = _date;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      await _repository.saveWeight(day, kilograms);
      final history = await _repository.loadWeights();
      if (!mounted) return;
      setState(() => _history = history);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Weight saved.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save weight. Try again.')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Weight Log')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (_loadFailed)
              TextButton(
                  onPressed: _load, child: const Text('Retry loading weight'))
            else if (_loading)
              const Text('Loading weight history…')
            else ...[
              Form(
                key: _form,
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _saving ? null : _pickDate,
                          icon: const Icon(Icons.calendar_today_outlined),
                          label: Text(_date == _today
                              ? 'Today'
                              : dates.formatFullDate(_date)),
                        ),
                        const SizedBox(height: 12),
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(value: false, label: Text('lb')),
                            ButtonSegment(value: true, label: Text('kg')),
                          ],
                          selected: {_metric},
                          onSelectionChanged: _saving
                              ? null
                              : (selection) => _selectUnit(selection.single),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _weight,
                          enabled: !_saving,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                            labelText: 'Weight',
                            suffixText: _metric ? 'kg' : 'lb',
                            border: const OutlineInputBorder(),
                          ),
                          validator: (_) {
                            final value = _amount;
                            return value == null ||
                                    !value.isFinite ||
                                    value <= 0
                                ? 'Enter a weight greater than zero.'
                                : null;
                          },
                          onFieldSubmitted: (_) => _save(),
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _saving ? null : _save,
                          child: const Text('Save weight'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_history.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text('History', style: Theme.of(context).textTheme.titleLarge),
                for (final entry in _history.entries)
                  ListTile(
                    title: Text(dates.formatMediumDate(entry.key)),
                    trailing: Text(
                        '${_format(entry.value)} ${_metric ? 'kg' : 'lb'}'),
                    onTap: _saving ? null : () => _selectDate(entry.key),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
