import 'package:flutter/material.dart';
import 'package:macro_time/features/profile/data/daily_tracking_repository.dart';
import 'package:macro_time/features/profile/models/daily_tracking.dart';

TimeOfDay _timeOfDay(int minutes) =>
    TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);

String _time(BuildContext context, int minutes) =>
    _timeOfDay(minutes).format(context);

class WorkScheduleScreen extends StatefulWidget {
  const WorkScheduleScreen({super.key});

  @override
  State<WorkScheduleScreen> createState() => _WorkScheduleScreenState();
}

class _WorkScheduleScreenState extends State<WorkScheduleScreen> {
  final _repository = DailyTrackingRepository.instance;
  late Future<List<WorkShift>> _shifts = _repository.loadShifts();

  Future<void> _edit([WorkShift? shift]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => _WorkShiftEditor(shift: shift),
    ));
    if (saved == true && mounted) {
      _reload();
    }
  }

  void _reload() {
    setState(() {
      _shifts = _repository.loadShifts();
    });
  }

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Work Schedule')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            FilledButton.icon(
              onPressed: _edit,
              icon: const Icon(Icons.add),
              label: const Text('Add shift'),
            ),
            const SizedBox(height: 12),
            FutureBuilder<List<WorkShift>>(
              future: _shifts,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: _reload,
                    child: const Text('Retry loading shifts'),
                  );
                }
                if (!snapshot.hasData) return const Text('Loading shifts…');
                final shifts = snapshot.data!;
                if (shifts.isEmpty) {
                  return const Text(
                      'Add your work hours so AI Coach can plan when you can eat.');
                }
                return Column(
                  children: [
                    for (final shift in shifts)
                      Card(
                        child: ListTile(
                          title: Text(dates.formatFullDate(shift.date)),
                          subtitle: Text(
                            '${_time(context, shift.start)} – ${_time(context, shift.end)}'
                            '${shift.overnight ? ' next day' : ''}\n'
                            '${switch (shift.mealAccess) {
                              WorkMealAccess.anytime =>
                                'Can eat during this shift',
                              WorkMealAccess.breakOnly =>
                                'Meal break ${_time(context, shift.breakStart!)} – ${_time(context, shift.breakEnd!)}',
                              WorkMealAccess.none =>
                                'Meals before or after work',
                            }}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _edit(shift),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkShiftEditor extends StatefulWidget {
  const _WorkShiftEditor({this.shift});
  final WorkShift? shift;

  @override
  State<_WorkShiftEditor> createState() => _WorkShiftEditorState();
}

class _WorkShiftEditorState extends State<_WorkShiftEditor> {
  final _repository = DailyTrackingRepository.instance;
  late DateTime _date =
      widget.shift?.date ?? DateUtils.dateOnly(DateTime.now());
  late int? _start = widget.shift?.start;
  late int? _end = widget.shift?.end;
  late WorkMealAccess? _mealAccess = widget.shift?.mealAccess;
  late int? _breakStart = widget.shift?.breakStart;
  late int? _breakEnd = widget.shift?.breakEnd;
  bool _choosingMeals = false;
  bool _saving = false;
  String? _error;

  void _update(VoidCallback change) {
    setState(() {
      change();
      _error = null;
    });
  }

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (selected != null && mounted) _update(() => _date = selected);
  }

  Future<void> _pickTime(int initial, ValueChanged<int> setTime) async {
    final result = await showTimePicker(
        context: context, initialTime: _timeOfDay(initial));
    if (result != null && mounted) {
      _update(() => setTime(result.hour * 60 + result.minute));
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final shift = WorkShift(
      date: _date,
      start: _start!,
      end: _end!,
      mealAccess: _mealAccess!,
      breakStart: _breakStart,
      breakEnd: _breakEnd,
    );
    if (shift.mealAccess == WorkMealAccess.breakOnly && !shift.hasValidBreak) {
      setState(() => _error = 'Choose a meal break within your shift.');
      return;
    }
    setState(() => _saving = true);
    try {
      await _repository.saveShift(shift, previousKey: widget.shift?.key);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = error is FormatException
              ? error.message.toString()
              : 'Could not save shift. Try again.';
        });
      }
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this shift?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await _repository.deleteShift(widget.shift!.key);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not remove shift. Try again.';
        });
      }
    }
  }

  Widget _timeButton(
          String label, int? value, int fallback, ValueChanged<int> change) =>
      OutlinedButton.icon(
        onPressed: _saving ? null : () => _pickTime(value ?? fallback, change),
        icon: const Icon(Icons.access_time),
        label:
            Text(value == null ? label : '$label · ${_time(context, value)}'),
      );

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.shift == null ? 'Add shift' : 'Edit shift')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (!_choosingMeals) ...[
              OutlinedButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(dates.formatFullDate(_date)),
              ),
              const SizedBox(height: 12),
              _timeButton(
                  'Start time', _start, 9 * 60, (value) => _start = value),
              _timeButton('End time', _end, 17 * 60, (value) => _end = value),
              if (_start != null && _end != null && _end! < _start!)
                const Text('This shift ends the following day.'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _start == null || _end == null || _start == _end
                    ? null
                    : () => _update(() => _choosingMeals = true),
                child: const Text('Continue'),
              ),
              if (widget.shift != null)
                TextButton(
                    onPressed: _saving ? null : _delete,
                    child: const Text('Remove shift')),
            ] else ...[
              Text('Can you eat during this shift?',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              for (final access in WorkMealAccess.values)
                ListTile(
                  leading: Icon(_mealAccess == access
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked),
                  selected: _mealAccess == access,
                  title: Text(access.label),
                  onTap: _saving
                      ? null
                      : () => _update(() => _mealAccess = access),
                ),
              if (_mealAccess == WorkMealAccess.breakOnly) ...[
                _timeButton('Break starts', _breakStart, _start!,
                    (value) => _breakStart = value),
                _timeButton('Break ends', _breakEnd, _breakStart ?? _start!,
                    (value) => _breakEnd = value),
              ],
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _saving || _mealAccess == null ? null : _save,
                child: const Text('Save shift'),
              ),
              TextButton(
                onPressed: _saving
                    ? null
                    : () => _update(() => _choosingMeals = false),
                child: const Text('Back to shift hours'),
              ),
            ],
            if (_error != null)
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
      ),
    );
  }
}
