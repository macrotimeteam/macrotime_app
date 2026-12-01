import 'dart:convert';

import 'package:image_picker/image_picker.dart';
import 'package:macro_time/core/firebase/verified_photo_callable.dart';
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

  factory SchedulePhotoEntry.fromJson(Map<String, dynamic> json) {
    int minutes(String time) {
      final parts = time.split(':');
      return int.parse(parts.first) * 60 + int.parse(parts.last);
    }

    return SchedulePhotoEntry(
      start: minutes(json['start'] as String),
      end: minutes(json['end'] as String),
      date: planDate(json['date']),
      weekdays: (json['weekdays'] as List).cast<int>().toSet(),
      label: json['label'] as String?,
    );
  }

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
    final bytes = await image.readAsBytes();
    final mime = switch (bytes) {
      [0xff, 0xd8, 0xff, ...] => 'image/jpeg',
      [0x89, 0x50, 0x4e, 0x47, ...] => 'image/png',
      [0x52, 0x49, 0x46, 0x46, _, _, _, _, 0x57, 0x45, 0x42, 0x50, ...] =>
        'image/webp',
      [_, _, _, _, 0x66, 0x74, 0x79, 0x70, ...]
          when RegExp(r'heic|heix|mif1')
              .hasMatch(latin1.decode(bytes.take(40).toList())) =>
        'image/heic',
      _ =>
        throw const FormatException('Choose a JPEG, PNG, WebP, or HEIC photo.'),
    };
    final result = await VerifiedPhotoCallable.call(
        'analyzeSchedulePhoto',
        {
          'kind': kind.name,
          'imageBase64': base64Encode(bytes),
          'mimeType': mime,
        },
        timeout: const Duration(seconds: 45));
    return SchedulePhotoResult(
      entries: [
        for (final row in result['entries'] as List)
          SchedulePhotoEntry.fromJson(Map<String, dynamic>.from(row as Map)),
      ],
      endDates: {if (planDate(result['endDate']) case final end?) end},
      uncertain: result['uncertain'] == true,
    );
  }
}
