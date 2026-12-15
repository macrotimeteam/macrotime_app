import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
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

String _mealWindow(BuildContext context, MealCategory meal) {
  final (start, end) = scheduleMealWindows[meal]!;
  return _hours(context, start, end);
}

String _scheduleDates(BuildContext context, ScheduleBlock block) {
  final start = _date(context, block.hours.date);
  if (block.repeat == ScheduleRepeat.once) return start;
  final end = block.lastDate;
  return '${block.repeat.label} · ${end == null ? 'From $start' : '$start – ${_date(context, end)}'}';
}

class SchedulesScreen extends StatelessWidget {
  const SchedulesScreen({super.key, this.repository});
  final DailyTrackingRepository? repository;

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
                          builder: (_) => ScheduleScreen(
                              kind: kind, repository: repository)),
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
    this.repository,
  });

  final ScheduleKind kind;
  final SchedulePhotoService photos;
  final DailyTrackingRepository? repository;

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  DailyTrackingRepository get _repository =>
      widget.repository ?? DailyTrackingRepository.instance;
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
    if (_reading || MealPlanningActivity.isPlanning(context, listen: false))
      return;
    final source = await _choosePhotoSource(context);
    if (!mounted ||
        source == null ||
        MealPlanningActivity.isPlanning(context, listen: false)) return;
    final uploadedOn = scheduleDay(DateTime.now());
    setState(() => _reading = true);
    try {
      final result = await widget.photos.import(widget.kind, source);
      if (!mounted ||
          result == null ||
          MealPlanningActivity.isPlanning(context, listen: false)) return;
      if (result.entries.isEmpty && result.endDates.isEmpty) {
        _message(
            'No clear schedule found. Try a closer photo or add it manually.');
        return;
      }
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => _SchedulePhotoReview(
          kind: widget.kind,
          photos: widget.photos,
          result: result,
          uploadedOn: uploadedOn,
          repository: _repository,
        ),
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
    final planning = MealPlanningActivity.isPlanning(context);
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
            if (!kIsWeb &&
                (defaultTargetPlatform == TargetPlatform.iOS ||
                    defaultTargetPlatform == TargetPlatform.android))
              OutlinedButton.icon(
                onPressed: _reading || planning ? null : _importPhoto,
                icon: const Icon(Icons.document_scanner_outlined),
                label: Text(_reading ? 'Reading schedule…' : 'Import photos'),
              ),
            if (planning) const Text(MealPlanningActivity.scansPaused),
            if (_reading) const LinearProgressIndicator(),
            const SizedBox(height: 16),
            if (kind == ScheduleKind.work) ...[
              Text('Meal windows',
                  style: Theme.of(context).textTheme.titleSmall),
              for (final meal in scheduleMealWindows.keys)
                Text(
                    '${scheduleMealLabel(meal)} · ${_mealWindow(context, meal)}'),
              const SizedBox(height: 16),
            ],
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
                            if (kind == ScheduleKind.work)
                              ..._mealLabels(context, entry),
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

Iterable<String> _mealLabels(
  BuildContext context,
  ScheduleBlock block,
) sync* {
  if (block.mealTiming.isEmpty) {
    if (block.hours.mealAccess == WorkMealAccess.breakOnly) {
      yield 'Meal break ${_hours(context, block.hours.breakStart!, block.hours.breakEnd!)}';
    } else if (block.hours.mealAccess == WorkMealAccess.none) {
      yield 'Meals before or after ${block.kind.place}';
    }
  }
  for (final entry in block.mealTiming.entries) {
    yield '${scheduleMealLabel(entry.key)} · ${entry.value.label(entry.key)}';
  }
}

Future<ImageSource?> _choosePhotoSource(BuildContext context) =>
    showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                  'Your phone reads the photos. Review the schedule before saving.'),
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
              title: const Text('Choose photos'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );

Future<DateTime?> _scheduleDatePicker(BuildContext context, DateTime initial) {
  final firstDate = DateTime(2000);
  final lastDate = DateTime(2100, 12, 31);
  return showDatePicker(
    context: context,
    initialDate: initial.isBefore(firstDate)
        ? firstDate
        : initial.isAfter(lastDate)
            ? lastDate
            : initial,
    firstDate: firstDate,
    lastDate: lastDate,
  );
}

List<MealCategory> _affectedMeals(List<ScheduleBlock> blocks) => [
      for (final meal in scheduleMealWindows.keys)
        if (blocks.any((block) =>
            block.kind == ScheduleKind.work && block.overlapsMeal(meal)))
          meal,
    ];

Future<Map<MealCategory, ScheduleMealTiming>?> _chooseMeals(
  BuildContext context,
  List<MealCategory> affected,
  Map<MealCategory, ScheduleMealTiming> initial,
) =>
    Navigator.of(context).push<Map<MealCategory, ScheduleMealTiming>>(
      MaterialPageRoute(
        builder: (_) =>
            _ScheduleMealPreferences(affected: affected, initial: initial),
      ),
    );

class _ScheduleEditor extends StatefulWidget {
  const _ScheduleEditor({
    required this.kind,
    this.existing,
    this.photo,
    this.persist,
    this.remove,
  });

  final ScheduleKind kind;
  final ScheduleBlock? existing;
  final SchedulePhotoEntry? photo;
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
      (_repeat == ScheduleRepeat.thisWeek
          ? _monday
          : scheduleDay(DateTime.now()));
  DateTime get _monday {
    final now = DateTime.now();
    return scheduleDay(now, DateTime.monday - now.weekday);
  }

  late DateTime? _endDate = widget.existing?.endDate;
  late ScheduleRepeat _repeat = widget.existing?.repeat ??
      (widget.photo != null
          ? (widget.photo!.date == null
              ? ScheduleRepeat.weekly
              : ScheduleRepeat.once)
          : widget.kind == ScheduleKind.school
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
  late Map<MealCategory, ScheduleMealTiming> _timing =
      widget.kind == ScheduleKind.school
          ? {}
          : widget.existing?.mealTiming ?? {};
  bool _saving = false;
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
    final initial = end ? _endDate ?? _startDate : _startDate;
    final selected = await _scheduleDatePicker(context, initial);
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

  ScheduleBlock _entry() => ScheduleBlock(
        id: _id,
        kind: widget.kind,
        hours: WorkShift(
          date: _startDate,
          start: _start!,
          end: _end!,
          mealAccess: widget.kind == ScheduleKind.school
              ? WorkMealAccess.none
              : widget.existing?.hours.mealAccess ?? WorkMealAccess.anytime,
          breakStart: widget.kind == ScheduleKind.work
              ? widget.existing?.hours.breakStart
              : null,
          breakEnd: widget.kind == ScheduleKind.work
              ? widget.existing?.hours.breakEnd
              : null,
        ),
        repeat: _repeat,
        endDate: _repeat == ScheduleRepeat.weekly ? _endDate : null,
        weekdays: _repeat == ScheduleRepeat.once ? const {} : Set.of(_days),
        label: _name.text.trim().isEmpty ? null : _name.text.trim(),
      );

  Future<void> _continue() async {
    FocusScope.of(context).unfocus();
    final block = _entry();
    final error = block.timingError;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    if (widget.photo != null) {
      Navigator.of(context).pop(block);
      return;
    }
    final affected = _affectedMeals([block]);
    if (affected.isNotEmpty) {
      final choices = await _chooseMeals(context, affected, _timing);
      if (!mounted || choices == null) return;
      _timing = choices;
    }
    setState(() => _saving = true);
    try {
      final entry = block.withMealTiming(_timing);
      await widget.persist?.call(entry);
      if (mounted) Navigator.of(context).pop(entry);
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
    final reviewing = widget.photo != null;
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
            if (!reviewing)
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
                  for (var day = DateTime.monday; day <= DateTime.sunday; day++)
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
              if (!reviewing && kind == ScheduleKind.work)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () =>
                        _update(() => _days.addAll(const {1, 2, 3, 4, 5})),
                    child: const Text('Select Monday–Friday'),
                  ),
                ),
            ],
            if (!reviewing || _repeat == ScheduleRepeat.once)
              OutlinedButton.icon(
                onPressed: _saving ? null : _pickDate,
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(
                    '${_repeat == ScheduleRepeat.once ? 'Date' : 'Start date'} · ${_date(context, _startDate)}'),
              ),
            if (!reviewing && _repeat == ScheduleRepeat.weekly)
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
              onPressed:
                  _saving || _start == null || _end == null ? null : _continue,
              child: Text(reviewing
                  ? 'Done'
                  : kind == ScheduleKind.school ||
                          (_start != null &&
                              _end != null &&
                              _affectedMeals([_entry()]).isEmpty)
                      ? 'Save ${kind.entry}'
                      : 'Continue'),
            ),
            if (widget.remove != null)
              TextButton(
                onPressed: _saving ? null : _delete,
                child: Text('Remove ${kind.entry}'),
              ),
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
  const _SchedulePhotoReview({
    required this.kind,
    required this.photos,
    required this.result,
    required this.uploadedOn,
    required this.repository,
  });

  final ScheduleKind kind;
  final SchedulePhotoService photos;
  final SchedulePhotoResult result;
  final DateTime uploadedOn;
  final DailyTrackingRepository repository;

  @override
  State<_SchedulePhotoReview> createState() => _SchedulePhotoReviewState();
}

class _SchedulePhotoReviewState extends State<_SchedulePhotoReview> {
  late var _entries = widget.result.entries.toList();
  late var _endDates = widget.result.endDates;
  late bool _uncertain = widget.result.uncertain;
  bool _reading = false;

  Future<void> _addPhotos() async {
    if (_reading || MealPlanningActivity.isPlanning(context, listen: false))
      return;
    final source = await _choosePhotoSource(context);
    if (!mounted ||
        source == null ||
        MealPlanningActivity.isPlanning(context, listen: false)) return;
    setState(() => _reading = true);
    try {
      final result = await widget.photos.import(widget.kind, source);
      if (!mounted ||
          result == null ||
          MealPlanningActivity.isPlanning(context, listen: false)) return;
      final combined = SchedulePhotoResult.merge([
        SchedulePhotoResult(
          entries: _entries,
          endDates: _endDates,
          uncertain: _uncertain,
        ),
        result,
      ]);
      setState(() {
        _entries = combined.entries;
        _endDates = combined.endDates;
        _uncertain = combined.uncertain;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is FormatException
              ? error.message
              : 'Could not read the new photos. Try again.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _edit(int index) async {
    final block = await Navigator.of(context).push<ScheduleBlock>(
      MaterialPageRoute(
        builder: (_) =>
            _ScheduleEditor(kind: widget.kind, photo: _entries[index]),
      ),
    );
    if (!mounted || block == null) return;
    setState(() => _entries[index] = SchedulePhotoEntry(
          start: block.hours.start,
          end: block.hours.end,
          weekdays: block.weekdays,
          label: block.label,
          date: block.repeat == ScheduleRepeat.once ? block.hours.date : null,
        ));
  }

  Future<void> _continue() async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => _ScheduleImportDates(
        kind: widget.kind,
        entries: List.of(_entries),
        uploadedOn: widget.uploadedOn,
        detectedEnd: _endDates.length == 1 ? _endDates.single : null,
        conflictingEndDates: _endDates.length > 1,
        repository: widget.repository,
      ),
    ));
    if (mounted && saved == true) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Review schedule')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(widget.kind == ScheduleKind.school
                  ? 'Check the class names, days, and hours.'
                  : 'Check the days and hours of your shifts.'),
              if (_uncertain)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                      'Some details may be missing. Compare with the original photos.'),
                ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _reading || MealPlanningActivity.isPlanning(context)
                    ? null
                    : _addPhotos,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(_reading ? 'Reading photos…' : 'Add more photos'),
              ),
              if (MealPlanningActivity.isPlanning(context))
                const Text(MealPlanningActivity.scansPaused),
              if (_reading) const LinearProgressIndicator(),
              if (_entries.isEmpty)
                const Text('Add more photos to find schedule entries.'),
              for (final (index, row) in _entries.indexed)
                Card(
                  child: ListTile(
                    title:
                        Text(row.label ?? _hours(context, row.start, row.end)),
                    subtitle: Text([
                      if (row.label != null)
                        _hours(context, row.start, row.end),
                      if (row.date case final date?)
                        _date(context, date)
                      else
                        _daysLabel(row.weekdays),
                    ].join('\n')),
                    onTap: _reading ? null : () => _edit(index),
                    trailing: IconButton(
                      tooltip: 'Remove entry',
                      onPressed: _reading
                          ? null
                          : () => setState(() => _entries.removeAt(index)),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                ),
            ],
          ),
        ),
        bottomNavigationBar: _ScheduleNextButton(
          label: 'Continue',
          onPressed: _entries.isEmpty || _reading ? null : _continue,
        ),
      );
}

class _ScheduleImportDates extends StatefulWidget {
  const _ScheduleImportDates({
    required this.kind,
    required this.entries,
    required this.uploadedOn,
    required this.detectedEnd,
    required this.conflictingEndDates,
    required this.repository,
  });

  final ScheduleKind kind;
  final List<SchedulePhotoEntry> entries;
  final DateTime uploadedOn;
  final DateTime? detectedEnd;
  final bool conflictingEndDates;
  final DailyTrackingRepository repository;

  @override
  State<_ScheduleImportDates> createState() => _ScheduleImportDatesState();
}

class _ScheduleImportDatesState extends State<_ScheduleImportDates> {
  late DateTime _start = widget.uploadedOn;
  late DateTime? _end = widget.detectedEnd;
  late final _ids = [
    for (final _ in widget.entries) DailyTrackingRepository.newScheduleId()
  ];
  Map<MealCategory, ScheduleMealTiming> _timing = {};
  String? _error;
  bool _saving = false;

  List<ScheduleBlock> _blocks() => [
        for (final (index, row) in widget.entries.indexed)
          ScheduleBlock(
            id: _ids[index],
            kind: widget.kind,
            hours: WorkShift(
              date: row.date ?? _start,
              start: row.start,
              end: row.end,
              mealAccess: widget.kind == ScheduleKind.school
                  ? WorkMealAccess.none
                  : WorkMealAccess.anytime,
            ),
            repeat:
                row.date == null ? ScheduleRepeat.weekly : ScheduleRepeat.once,
            weekdays: row.weekdays,
            endDate: row.date == null ? _end : null,
            label: row.label,
          ),
      ];

  Future<void> _pick({bool end = false}) async {
    final date =
        await _scheduleDatePicker(context, end ? _end ?? _start : _start);
    if (date == null || !mounted) return;
    setState(() {
      if (end) {
        _end = date;
      } else {
        _start = date;
      }
      _error = null;
    });
  }

  Future<void> _submit(
      List<ScheduleBlock> blocks, List<MealCategory> affected) async {
    final end = _end;
    if (end != null && end.isBefore(_start)) {
      setState(
          () => _error = 'The end date must be on or after the start date.');
      return;
    }
    if (blocks.any((block) =>
        block.timingError != null ||
        (block.repeat == ScheduleRepeat.once &&
            (block.hours.date.isBefore(_start) ||
                (end != null && block.hours.date.isAfter(end)))))) {
      setState(() => _error =
          'Choose dates that cover all entries, or go back to edit the schedule.');
      return;
    }
    if (affected.isNotEmpty) {
      final choices = await _chooseMeals(context, affected, _timing);
      if (!mounted || choices == null) return;
      _timing = choices;
    }
    setState(() => _saving = true);
    try {
      await widget.repository
          .saveSchedules(blocks.map((block) => block.withMealTiming(_timing)));
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save the schedule. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocks = _blocks();
    final affected = _affectedMeals(blocks);
    return Scaffold(
      appBar: AppBar(title: const Text('Schedule dates')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text('Set one date range for the whole schedule.'),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_today_outlined),
              onPressed: _saving ? null : _pick,
              label: Text('Start date · ${_date(context, _start)}'),
            ),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.event_outlined),
                    onPressed: _saving ? null : () => _pick(end: true),
                    label: Text(_end == null
                        ? 'End date (optional)'
                        : 'End date · ${_date(context, _end!)}'),
                  ),
                ),
                if (_end != null)
                  IconButton(
                    tooltip: 'Clear end date',
                    onPressed: _saving
                        ? null
                        : () => setState(() {
                              _end = null;
                              _error = null;
                            }),
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            if (widget.conflictingEndDates && _end == null)
              const Text(
                  'The photos show different end dates. Choose the one that applies.'),
            if (_error case final error?)
              Text(error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
      ),
      bottomNavigationBar: _ScheduleNextButton(
        label: _saving
            ? 'Saving…'
            : affected.isEmpty
                ? 'Save schedule'
                : 'Continue',
        onPressed: _saving ? null : () => _submit(blocks, affected),
      ),
    );
  }
}

class _ScheduleMealPreferences extends StatefulWidget {
  const _ScheduleMealPreferences(
      {required this.affected, required this.initial});

  final List<MealCategory> affected;
  final Map<MealCategory, ScheduleMealTiming> initial;

  @override
  State<_ScheduleMealPreferences> createState() =>
      _ScheduleMealPreferencesState();
}

class _ScheduleMealPreferencesState extends State<_ScheduleMealPreferences> {
  late final _selected = {
    for (final meal in widget.affected)
      if (widget.initial[meal] case final choice?) meal: choice,
  };

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Meal preferences')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                  'Can you eat when your schedule overlaps these meals?'),
              const SizedBox(height: 16),
              for (final meal in widget.affected)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DropdownButtonFormField<ScheduleMealTiming>(
                    key: ValueKey(meal),
                    initialValue: _selected[meal],
                    decoration: InputDecoration(
                      labelText: scheduleMealLabel(meal),
                      helperText: _mealWindow(context, meal),
                    ),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem(child: Text('No preference')),
                      for (final choice in ScheduleMealTiming.values)
                        DropdownMenuItem(
                            value: choice, child: Text(choice.label(meal))),
                    ],
                    onChanged: (choice) => setState(() {
                      if (choice == null) {
                        _selected.remove(meal);
                      } else {
                        _selected[meal] = choice;
                      }
                    }),
                  ),
                ),
            ],
          ),
        ),
        bottomNavigationBar: _ScheduleNextButton(
          label: 'Save preferences',
          onPressed: () => Navigator.of(context).pop(_selected),
        ),
      );
}

class _ScheduleNextButton extends StatelessWidget {
  const _ScheduleNextButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
          child: FilledButton(onPressed: onPressed, child: Text(label)),
        ),
      );
}
