import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/profile/models/schedule_block.dart';

class SchedulePhotoEntry {
  const SchedulePhotoEntry({
    required this.start,
    required this.end,
    this.date,
    this.weekdays = const {},
    this.label,
  });

  final DateTime? date;
  final Set<int> weekdays;
  final int start, end;
  final String? label;
}

class SchedulePhotoResult {
  const SchedulePhotoResult({
    required this.entries,
    this.endDates = const {},
    this.uncertain = false,
  });

  factory SchedulePhotoResult.merge(Iterable<SchedulePhotoResult> parts) {
    final unique = <(DateTime?, int, int, String?), SchedulePhotoEntry>{};
    final endDates = <DateTime>{};
    var uncertain = false;
    for (final part in parts) {
      uncertain |= part.uncertain || part.entries.isEmpty;
      endDates.addAll(part.endDates);
      for (final entry in part.entries) {
        final key =
            (entry.date, entry.start, entry.end, entry.label?.toLowerCase());
        final existing = unique[key];
        unique[key] = existing == null
            ? entry
            : SchedulePhotoEntry(
                start: entry.start,
                end: entry.end,
                date: entry.date,
                label: existing.label,
                weekdays: {...existing.weekdays, ...entry.weekdays},
              );
      }
    }
    return SchedulePhotoResult(
      entries: unique.values.toList(),
      endDates: endDates,
      uncertain: uncertain || endDates.length > 1,
    );
  }

  final List<SchedulePhotoEntry> entries;
  final Set<DateTime> endDates;
  final bool uncertain;

  DateTime? get endDate => endDates.length == 1 ? endDates.single : null;
}

class SchedulePhotoService {
  const SchedulePhotoService();

  Future<SchedulePhotoResult?> import(
      ScheduleKind kind, ImageSource source) async {
    const photoLimit = 8;
    final picker = ImagePicker();
    final List<XFile> images;
    if (source == ImageSource.gallery) {
      images = await picker.pickMultiImage(
        limit: photoLimit,
        maxWidth: 2800,
        maxHeight: 2800,
        imageQuality: 92,
        requestFullMetadata: false,
      );
    } else {
      final image = await picker.pickImage(
        source: source,
        maxWidth: 2800,
        maxHeight: 2800,
        imageQuality: 92,
        requestFullMetadata: false,
      );
      images = [if (image != null) image];
    }
    if (images.isEmpty) return null;
    if (images.length > photoLimit) {
      throw const FormatException('Choose up to eight photos at a time.');
    }
    final scans = await Future.wait(images.map((image) async {
      try {
        return (result: await _readPhoto(kind, image), error: null);
      } catch (error) {
        return (result: null, error: error);
      }
    }));
    if (scans.every((scan) => scan.result == null)) throw scans.first.error!;
    return SchedulePhotoResult.merge([
      for (final scan in scans)
        scan.result ?? const SchedulePhotoResult(entries: [], uncertain: true),
    ]);
  }

  Future<SchedulePhotoResult> _readPhoto(ScheduleKind kind, XFile image) async {
    if (await image.length() > 8 * 1024 * 1024) {
      throw const FormatException('Choose a schedule photo smaller than 8 MB.');
    }
    const vision = MethodChannel('macrotime/food_vision');
    final evidence = await vision.invokeMapMethod<String, dynamic>('inspect', {
      if (defaultTargetPlatform == TargetPlatform.android)
        'path': image.path
      else
        'photo': await image.readAsBytes(),
      'schedule': true,
    });
    return parseSchedulePhotoLines(
      List<String>.from(evidence?['lines'] ?? const []),
      kind: kind,
    );
  }
}

const _weekdayNames = [
  'mon(?:day)?',
  'tue(?:s(?:day)?)?',
  'wed(?:nesday)?',
  'thu(?:rs?(?:day)?)?',
  'fri(?:day)?',
  'sat(?:urday)?',
  'sun(?:day)?',
];
final _dayName =
    RegExp(r'\b(?:' + _weekdayNames.join('|') + r')\b', caseSensitive: false);
final _dayRange = RegExp(
    r'\b(' +
        _weekdayNames.join('|') +
        r')\s*(?:-|to|through)\s*(' +
        _weekdayNames.join('|') +
        r')\b',
    caseSensitive: false);
final _compactDays = RegExp(r'\b(?:Th|Sa|Su|[MTWRF]){2,}\b');
final _clockRange = RegExp(
    r'\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*(?:-|to)\s*'
    r'(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b',
    caseSensitive: false);
final _photoDate = RegExp(
    r'\b(?:\d{4}-\d{2}-\d{2}|\d{1,2}/\d{1,2}/(?:\d{4}|\d{2})|'
    r'(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|'
    r'Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|'
    r'Dec(?:ember)?)\s+\d{1,2},?\s+\d{4})\b',
    caseSensitive: false);
final _endLabel = RegExp(
    r'\b(?:end(?:ing)? date|ends?(?: on)?|last (?:day|class|shift)|through|until)\b',
    caseSensitive: false);
final _courseCode = RegExp(r'^[A-Z]{2,8}\s*\d{2,4}[A-Z]?\b');

/// Reads explicit dates and shifts from recognized text for the review screen.
SchedulePhotoResult parseSchedulePhotoLines(
  List<String> rawLines, {
  ScheduleKind kind = ScheduleKind.school,
}) {
  final lines = rawLines
      .map((line) => line
          .replaceAll(RegExp('[–—−]'), '-')
          .replaceAllMapped(
              RegExp(r'\b([ap])\s*\.\s*m\.?', caseSensitive: false),
              (match) => '${match[1]}m')
          .trim())
      .where((line) => line.isNotEmpty)
      .toList();
  final parts = <SchedulePhotoResult>[];
  String section = '';
  String? courseName;
  bool uncertain = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (kind == ScheduleKind.school && _courseCode.hasMatch(line)) {
      final firstColumn = line.split('|').first.trim();
      final time = _scheduleTimes(firstColumn).firstOrNull;
      courseName = _scheduleLabel(firstColumn.substring(0, time?.start));
      section = '';
    }
    final end = _endLabel.firstMatch(line);
    if (end != null) {
      final suffix = line.substring(end.end);
      final dates = _photoDate
          .allMatches(suffix)
          .map((match) => _parsePrintedDate(match.group(0)!))
          .whereType<DateTime>()
          .toSet();
      if (dates.isNotEmpty)
        parts.add(SchedulePhotoResult(entries: const [], endDates: dates));
      if (dates.isNotEmpty || _scheduleTimes(line).isEmpty) continue;
    }

    final ranges = _scheduleTimes(line);
    if (ranges.isEmpty) {
      if (_daysIn(line).isNotEmpty || _photoDate.hasMatch(line)) section = line;
      continue;
    }
    if (ranges.length != 1) {
      uncertain = true;
      continue;
    }
    final range = ranges.single;
    final clock = _parseClocks(range);
    final prior = i > 0 ? lines[i - 1] : '';
    final next = i + 1 < lines.length ? lines[i + 1] : '';
    final ownDays = _daysIn(line);
    final nextDays = _scheduleTimes(next).isEmpty ? _daysIn(next) : <int>{};
    final days = ownDays.isNotEmpty
        ? ownDays
        : nextDays.isNotEmpty
            ? nextDays
            : _daysIn(section);
    final explicitDate = _photoDate.firstMatch(line) ??
        (_daysIn(section).isEmpty ? _photoDate.firstMatch(section) : null);
    final date =
        explicitDate == null ? null : _parsePrintedDate(explicitDate.group(0)!);
    if (clock == null || (days.isEmpty && date == null)) {
      uncertain = true;
      continue;
    }
    final label = courseName ??
        _scheduleLabel(line.replaceRange(range.start, range.end, '')) ??
        (_scheduleTimes(prior).isEmpty ? _scheduleLabel(prior) : null);
    parts.add(SchedulePhotoResult(entries: [
      SchedulePhotoEntry(
          start: clock.$1,
          end: clock.$2,
          weekdays: date == null ? days : const {},
          date: date,
          label: label),
    ]));
  }
  final result =
      SchedulePhotoResult.merge(parts.where((part) => part.entries.isNotEmpty));
  final endDates = parts.expand((part) => part.endDates).toSet();
  return SchedulePhotoResult(
      entries: result.entries,
      endDates: endDates,
      uncertain: uncertain || result.entries.isEmpty || endDates.length > 1);
}

List<RegExpMatch> _scheduleTimes(String line) => _clockRange
    .allMatches(line.replaceAllMapped(
        _photoDate, (date) => List.filled(date[0]!.length, ' ').join()))
    .toList();

Set<int> _daysIn(String text) {
  int number(String word) =>
      _weekdayNames.indexWhere((name) =>
          RegExp('^$name' r'$', caseSensitive: false).hasMatch(word)) +
      1;
  final result = <int>{
    for (final match in _dayName.allMatches(text)) number(match.group(0)!)
  };
  for (final range in _dayRange.allMatches(text)) {
    final start = number(range.group(1)!);
    final end = number(range.group(2)!);
    if (start <= end) result.addAll([for (var i = start; i <= end; i++) i]);
  }
  final compact = _compactDays.firstMatch(text)?.group(0)?.trim();
  if (compact != null) {
    const day = {
      'M': 1,
      'T': 2,
      'W': 3,
      'Th': 4,
      'R': 4,
      'F': 5,
      'Sa': 6,
      'Su': 7
    };
    result.addAll(RegExp(r'Th|Sa|Su|[MTWRF]')
        .allMatches(compact)
        .map((match) => day[match.group(0)]!));
  }
  return result;
}

(int, int)? _parseClocks(RegExpMatch range) {
  int? read(int index, String? period) {
    final hour = int.parse(range[index]!);
    final minute = int.parse(range[index + 1] ?? '0');
    if (minute >= 60 ||
        hour >= 24 ||
        (period != null && (hour == 0 || hour > 12))) return null;
    return (period == null ? hour : hour % 12 + (period == 'pm' ? 12 : 0)) *
            60 +
        minute;
  }

  final first = range[3]?.toLowerCase();
  final last = range[6]?.toLowerCase();
  if (first == null &&
      last == null &&
      (range[2] == null ||
          range[5] == null ||
          (int.parse(range[1]!) < 13 &&
              int.parse(range[4]!) < 13 &&
              range[1]!.length == 1))) return null;
  final start = read(1, first ?? last);
  final end = read(4, last ?? first);
  if (start == null || end == null || start == end) return null;
  // A single trailing AM/PM is normally shared by both times, except
  // when a range such as 11:30–12:45 PM crosses noon.
  if (start > end && first == null && last != null) {
    final earlier = (start + 720) % 1440;
    return earlier < end ? (earlier, end) : null;
  }
  if (start > end && last == null) return null;
  return (start, end);
}

DateTime? _parsePrintedDate(String printed) {
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(printed)) {
    try {
      return planDate(printed);
    } on FormatException {
      return null;
    }
  }
  final shortYear = RegExp(r'^\d{1,2}/\d{1,2}/(\d{2})$').firstMatch(printed);
  final date = shortYear == null
      ? printed.replaceAll(',', '')
      : printed.replaceRange(shortYear.start + printed.lastIndexOf('/') + 1,
          printed.length, '20${shortYear[1]}');
  for (final pattern in ['M/d/yyyy', 'MMM d yyyy', 'MMMM d yyyy']) {
    try {
      final parsed = DateFormat(pattern, 'en_US').parseStrict(date);
      if (parsed.year >= 2000 && parsed.year <= 2100) return parsed;
    } on FormatException {
      continue;
    }
  }
  return null;
}

String? _scheduleLabel(String text) {
  final label = text
      .replaceAll(_dayRange, ' ')
      .replaceAll(_dayName, ' ')
      .replaceAll(_photoDate, ' ')
      .replaceAll(_compactDays, ' ')
      .replaceAll(RegExp(r'^[ |,:;\-]+|[ |,:;\-]+$'), '')
      .trim();
  if (label.isEmpty ||
      !RegExp(r'[a-zA-Z]').hasMatch(label) ||
      RegExp(r'^(?:times?|schedule|days?(?: and times?)?|(?:meeting )?dates?|hours?|shift|class)$',
              caseSensitive: false)
          .hasMatch(label)) return null;
  return label.length <= 100 ? label : label.substring(0, 100);
}
