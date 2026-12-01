import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/features/profile/data/daily_tracking_repository.dart';
import 'package:macro_time/features/profile/data/schedule_photo_service.dart';
import 'package:macro_time/features/profile/models/daily_tracking.dart';
import 'package:macro_time/features/profile/models/schedule_block.dart';

TimeOfDay _timeOfDay(int minutes) =>
    TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);

String _time(BuildContext context, int minutes) =>
    _timeOfDay(minutes).format(context);

String _date(BuildContext context, DateTime date) =>
    MaterialLocalizations.of(context).formatShortDate(date);

const _weekdayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _hours(BuildContext context, int start, int end) =>
    '${_time(context, start)} – ${_time(context, end)}'
    '${end < start ? ' next day' : ''}';

String _scheduleDates(BuildContext context, ScheduleBlock block) {
  final start = _date(context, block.hours.date);
  if (block.repeat == ScheduleRepeat.once) return start;
  final end = block.lastDate;
  return '${block.repeat.label} · ${end == null ? 'From $start' : '$start – ${_date(context, end)}'}';
}

class SchedulesScreen extends StatelessWidget {
  const SchedulesScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Schedules')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              for (final kind in ScheduleKind.values)
                Card(
                  child: ListTile(
                    leading: Icon(kind == ScheduleKind.work
                        ? Icons.work_outline
                        : Icons.school_outlined),
                    title: Text(kind.title),
                    subtitle: Text(kind == ScheduleKind.work
                        ? 'Shifts and meal breaks'
                        : 'Classes and term dates'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                          builder: (_) => ScheduleScreen(kind: kind)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
}

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({
    super.key,
    required this.kind,
    this.photos = const SchedulePhotoService(),
  });

  final ScheduleKind kind;
  final SchedulePhotoService photos;

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  final _repository = DailyTrackingRepository.instance;
  late Future<List<ScheduleBlock>> _items = _repository.loadSchedules();
  bool _reading = false;

  Future<void> _edit(ScheduleBlock? block) async {
    final result = await Navigator.of(context).push<ScheduleBlock>(
      MaterialPageRoute(
        builder: (_) => _ScheduleEditor(
          kind: widget.kind,
          existing: block,
          persist: (entry) => _repository.saveSchedules([entry]),
          remove:
              block == null ? null : () => _repository.deleteSchedule(block.id),
        ),
      ),
    );
    if (mounted && (result != null || block != null)) _reload();
  }

  Future<void> _importPhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                  'Gemini reads the photo. You’ll review the schedule before saving.'),
            ),
            if (kIsWeb ||
                defaultTargetPlatform == TargetPlatform.iOS ||
                defaultTargetPlatform == TargetPlatform.android)
              ListTile(
                leading: const Icon(Icons.camera_alt_outlined),
                title: const Text('Take photo'),
                onTap: () => Navigator.pop(context, ImageSource.camera),
              ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose photo'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (!mounted || source == null) return;
    setState(() => _reading = true);
    try {
      final result = await widget.photos.import(widget.kind, source);
      if (!mounted || result == null) return;
      if (result.entries.isEmpty) {
        _message(
            'No clear schedule found. Try a closer photo or add it manually.');
        return;
      }
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => _SchedulePhotoReview(kind: widget.kind, result: result),
      ));
      if (mounted && saved == true) _reload();
    } catch (error) {
      if (mounted) {
        _message(error is FormatException
            ? error.message
            : 'Could not read that photo. Try again or add the schedule manually.');
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  void _message(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  void _reload() {
    final entries = _repository.loadSchedules();
    setState(() {
      _items = entries;
    });
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    return Scaffold(
      appBar: AppBar(title: Text(kind.title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            FilledButton.icon(
              onPressed: _reading ? null : () => _edit(null),
              icon: const Icon(Icons.add),
              label: Text('Add ${kind.entry}'),
            ),
            OutlinedButton.icon(
              onPressed: _reading ? null : _importPhoto,
              icon: const Icon(Icons.document_scanner_outlined),
              label: Text(_reading ? 'Reading schedule…' : 'Import photo'),
            ),
            if (_reading) const LinearProgressIndicator(),
            const SizedBox(height: 16),
            FutureBuilder<List<ScheduleBlock>>(
              future: _items,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: _reload,
                    child: const Text('Retry loading schedule'),
                  );
                }
                if (!snapshot.hasData) return const LinearProgressIndicator();
                final entries =
                    snapshot.data!.where((entry) => entry.kind == kind);
                if (entries.isEmpty) {
                  return Text(
                      'Add your ${kind.place} hours so AI Coach can plan when you can eat.');
                }
                return Column(
                  children: [
                    for (final entry in entries)
                      Card(
                        child: ListTile(
                          title: Text(entry.label ??
                              _hours(
                                  context, entry.hours.start, entry.hours.end)),
                          subtitle: Text([
                            if (entry.label != null)
                              _hours(
                                  context, entry.hours.start, entry.hours.end),
                            if (entry.repeat != ScheduleRepeat.once)
                              _daysLabel(entry.weekdays),
                            _scheduleDates(context, entry),
                            _mealAccessLabel(context, entry),
                          ].join('\n')),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _reading ? null : () => _edit(entry),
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

String _daysLabel(Set<int> weekdays) {
  final sorted = weekdays.toList()..sort();
  return sorted.map((day) => _weekdayLabels[day - 1]).join(', ');
}

String _mealAccessLabel(BuildContext context, ScheduleBlock block) =>
    switch (block.hours.mealAccess) {
      WorkMealAccess.anytime => 'Can eat during this ${block.kind.entry}',
      WorkMealAccess.breakOnly =>
        'Meal break ${_hours(context, block.hours.breakStart!, block.hours.breakEnd!)}',
      WorkMealAccess.none => 'Meals before or after ${block.kind.place}',
    };

class _ScheduleEditor extends StatefulWidget {
  const _ScheduleEditor({
    required this.kind,
    this.existing,
    this.photo,
    this.photoStart,
    this.photoEnd,
    this.persist,
    this.remove,
  });

  final ScheduleKind kind;
  final ScheduleBlock? existing;
  final SchedulePhotoEntry? photo;
  final DateTime? photoStart, photoEnd;
  final Future<void> Function(ScheduleBlock)? persist;
  final Future<void> Function()? remove;

  @override
  State<_ScheduleEditor> createState() => _ScheduleEditorState();
}

class _ScheduleEditorState extends State<_ScheduleEditor> {
  late final _id =
      widget.existing?.id ?? DailyTrackingRepository.newScheduleId();
  late DateTime _startDate = widget.existing?.hours.date ??
      widget.photo?.date ??
      widget.photoStart ??
      (_repeat == ScheduleRepeat.thisWeek
          ? _monday
          : scheduleDay(DateTime.now()));
  DateTime get _monday {
    final now = DateTime.now();
    return scheduleDay(now, DateTime.monday - now.weekday);
  }

  late DateTime? _endDate =
      widget.existing == null ? widget.photoEnd : widget.existing!.endDate;
  late ScheduleRepeat _repeat = widget.existing?.repeat ??
      (widget.photo?.weekdays.isNotEmpty == true
          ? (widget.kind == ScheduleKind.school || widget.photoEnd != null
              ? ScheduleRepeat.weekly
              : ScheduleRepeat.thisWeek)
          : widget.photo == null && widget.kind == ScheduleKind.school
              ? ScheduleRepeat.weekly
              : ScheduleRepeat.once);
  late final _name = TextEditingController(
      text: widget.existing?.label ?? widget.photo?.label);
  late final Set<int> _days = {
    ...?widget.existing?.weekdays,
    ...?widget.photo?.weekdays,
  };
  late int? _start = widget.existing?.hours.start ?? widget.photo?.start;
  late int? _end = widget.existing?.hours.end ?? widget.photo?.end;
  late WorkMealAccess? _mealAccess = widget.existing?.hours.mealAccess;
  late int? _breakStart = widget.existing?.hours.breakStart;
  late int? _breakEnd = widget.existing?.hours.breakEnd;
  bool _choosingMeals = false, _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _update(VoidCallback change) => setState(() {
        change();
        _error = null;
      });

  Future<void> _pickDate({bool end = false}) async {
    final firstDate = DateTime(2000);
    final lastDate = DateTime(2100, 12, 31);
    final initial = end ? _endDate ?? _startDate : _startDate;
    final selected = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(firstDate)
          ? firstDate
          : initial.isAfter(lastDate)
              ? lastDate
              : initial,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (selected == null || !mounted) return;
    _update(() {
      if (end) {
        _endDate = selected;
      } else {
        _startDate = selected;
      }
    });
  }

  Future<void> _pickTime(int initial, ValueChanged<int> setTime) async {
    final result = await showTimePicker(
        context: context, initialTime: _timeOfDay(initial));
    if (result != null && mounted) {
      _update(() => setTime(result.hour * 60 + result.minute));
    }
  }

  ScheduleBlock _entry(WorkMealAccess access) => ScheduleBlock(
        id: _id,
        kind: widget.kind,
        hours: WorkShift(
          date: _startDate,
          start: _start!,
          end: _end!,
          mealAccess: access,
          breakStart: _breakStart,
          breakEnd: _breakEnd,
        ),
        repeat: _repeat,
        endDate: _repeat == ScheduleRepeat.weekly ? _endDate : null,
        weekdays: _repeat == ScheduleRepeat.once ? const {} : Set.of(_days),
        label: _name.text.trim().isEmpty ? null : _name.text.trim(),
      );

  void _continue() {
    FocusScope.of(context).unfocus();
    final error = _entry(WorkMealAccess.none).timingError;
    if (error != null) {
      setState(() => _error = error);
    } else {
      _update(() => _choosingMeals = true);
    }
  }

  Future<void> _save() async {
    final block = _entry(_mealAccess!);
    if (_mealAccess == WorkMealAccess.breakOnly && !block.hours.hasValidBreak) {
      setState(() => _error = 'Choose a meal break within these hours.');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.persist?.call(block);
      if (mounted) Navigator.of(context).pop(block);
    } catch (_) {
      _failed('Could not save. Try again.');
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove this ${widget.kind.entry}?'),
        content: const Text('This removes every occurrence of this entry.'),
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
      await widget.remove!();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      _failed('Could not remove this entry. Try again.');
    }
  }

  void _failed(String message) {
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = message;
    });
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
    final kind = widget.kind;
    final reviewing = widget.persist == null;
    final heading = reviewing
        ? 'Review'
        : widget.existing == null
            ? 'Add'
            : 'Edit';
    return Scaffold(
      appBar: AppBar(title: Text('$heading ${kind.entry}')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (!_choosingMeals) ...[
              if (kind == ScheduleKind.school) ...[
                TextField(
                  controller: _name,
                  maxLength: 80,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.done,
                  onTapOutside: (_) => FocusScope.of(context).unfocus(),
                  decoration: const InputDecoration(
                    labelText: 'Class name (optional)',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
              ],
              DropdownButtonFormField<ScheduleRepeat>(
                initialValue: _repeat,
                decoration: const InputDecoration(labelText: 'Repeats'),
                items: [
                  for (final repeat in ScheduleRepeat.values)
                    DropdownMenuItem(value: repeat, child: Text(repeat.label)),
                ],
                onChanged: _saving
                    ? null
                    : (repeat) => _update(() {
                          if (_repeat == ScheduleRepeat.once &&
                              repeat == ScheduleRepeat.thisWeek &&
                              _startDate == scheduleDay(DateTime.now())) {
                            _startDate = _monday;
                          }
                          _repeat = repeat!;
                        }),
              ),
              const SizedBox(height: 12),
              if (_repeat != ScheduleRepeat.once) ...[
                Wrap(
                  spacing: 6,
                  children: [
                    for (var day = DateTime.monday;
                        day <= DateTime.sunday;
                        day++)
                      FilterChip(
                        label: Text(_weekdayLabels[day - 1]),
                        selected: _days.contains(day),
                        onSelected: (selected) => _update(() {
                          if (selected) {
                            _days.add(day);
                          } else {
                            _days.remove(day);
                          }
                        }),
                      ),
                  ],
                ),
                if (kind == ScheduleKind.work)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () =>
                          _update(() => _days.addAll(const {1, 2, 3, 4, 5})),
                      child: const Text('Select Monday–Friday'),
                    ),
                  ),
              ],
              OutlinedButton.icon(
                onPressed: _saving ? null : _pickDate,
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(
                    '${_repeat == ScheduleRepeat.once ? 'Date' : 'Start date'} · ${_date(context, _startDate)}'),
              ),
              if (_repeat == ScheduleRepeat.weekly)
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.event_outlined),
                        onPressed: () => _pickDate(end: true),
                        label: Text(_endDate == null
                            ? 'End date (optional)'
                            : 'End date · ${_date(context, _endDate!)}'),
                      ),
                    ),
                    if (_endDate != null)
                      IconButton(
                        tooltip: 'Clear end date',
                        onPressed: () => _update(() => _endDate = null),
                        icon: const Icon(Icons.close),
                      ),
                  ],
                ),
              const SizedBox(height: 8),
              _timeButton(
                  'Start time', _start, 9 * 60, (value) => _start = value),
              _timeButton('End time', _end, 17 * 60, (value) => _end = value),
              if (_start != null && _end != null && _end! < _start!)
                Text('This ${kind.entry} ends the following day.'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _saving || _start == null || _end == null
                    ? null
                    : _continue,
                child: const Text('Continue'),
              ),
              if (widget.remove != null)
                TextButton(
                  onPressed: _saving ? null : _delete,
                  child: Text('Remove ${kind.entry}'),
                ),
            ] else ...[
              Text('Can you eat during this ${kind.entry}?',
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
                child: Text(
                    reviewing ? 'Confirm ${kind.entry}' : 'Save ${kind.entry}'),
              ),
              TextButton(
                onPressed: _saving
                    ? null
                    : () => _update(() => _choosingMeals = false),
                child: Text('Back to ${kind.entry} hours'),
              ),
            ],
            if (_error case final error?)
              Text(error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
      ),
    );
  }
}

class _SchedulePhotoReview extends StatefulWidget {
  const _SchedulePhotoReview({required this.kind, required this.result});

  final ScheduleKind kind;
  final SchedulePhotoResult result;

  @override
  State<_SchedulePhotoReview> createState() => _SchedulePhotoReviewState();
}

class _SchedulePhotoReviewState extends State<_SchedulePhotoReview> {
  late final _remaining = widget.result.entries.toList();
  final _confirmed = <SchedulePhotoEntry, ScheduleBlock>{};
  bool _saving = false;

  Future<void> _edit(SchedulePhotoEntry row) async {
    final entry = await Navigator.of(context).push<ScheduleBlock>(
      MaterialPageRoute(
        builder: (_) => _ScheduleEditor(
          kind: widget.kind,
          existing: _confirmed[row],
          photo: row,
          photoStart: widget.result.startDate,
          photoEnd: widget.result.endDate,
        ),
      ),
    );
    if (mounted && entry != null) setState(() => _confirmed[row] = entry);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await DailyTrackingRepository.instance.saveSchedules(_confirmed.values);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Could not save the schedule. Try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Review schedule')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                  'Check each entry’s dates and times, then set when you can eat.'),
              if (widget.result.uncertain)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                      'Some details may be missing. Check against the original photo.'),
                ),
              const SizedBox(height: 12),
              if (_remaining.isEmpty)
                const Text(
                    'No entries left. Go back to import another photo or add an entry manually.'),
              for (final row in _remaining)
                Builder(builder: (context) {
                  final confirmed = _confirmed[row];
                  final start = confirmed?.hours.start ?? row.start;
                  final end = confirmed?.hours.end ?? row.end;
                  final label = confirmed == null ? row.label : confirmed.label;
                  return Card(
                    child: ListTile(
                      leading: Icon(confirmed == null
                          ? Icons.fact_check_outlined
                          : Icons.check_circle_outline),
                      title: Text(label ?? _hours(context, start, end)),
                      subtitle: Text([
                        if (label != null) _hours(context, start, end),
                        if (confirmed != null) ...[
                          if (confirmed.repeat != ScheduleRepeat.once)
                            _daysLabel(confirmed.weekdays),
                          _scheduleDates(context, confirmed),
                          _mealAccessLabel(context, confirmed),
                        ] else ...[
                          if (row.date case final date?)
                            _date(context, date)
                          else
                            _daysLabel(row.weekdays),
                          'Tap to review',
                        ],
                      ].join('\n')),
                      onTap: _saving ? null : () => _edit(row),
                      trailing: IconButton(
                        tooltip: 'Skip entry',
                        onPressed: _saving
                            ? null
                            : () => setState(() {
                                  _remaining.remove(row);
                                  _confirmed.remove(row);
                                }),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
            child: FilledButton(
              onPressed: _saving ||
                      _confirmed.isEmpty ||
                      _confirmed.length != _remaining.length
                  ? null
                  : _save,
              child: Text(_saving ? 'Saving…' : 'Save schedule'),
            ),
          ),
        ),
      );
}
