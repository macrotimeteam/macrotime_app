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
    this.startDate,
    this.endDate,
    this.uncertain = false,
  });

  final List<SchedulePhotoEntry> entries;
  final DateTime? startDate, endDate;
  final bool uncertain;
}

class SchedulePhotoService {
  const SchedulePhotoService();

  Future<SchedulePhotoResult?> import(
      ScheduleKind kind, ImageSource source) async {
    final image = await ImagePicker().pickImage(
      source: source,
      maxWidth: 2800,
      maxHeight: 2800,
      imageQuality: 92,
      requestFullMetadata: false,
    );
    if (image == null) return null;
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
      startDate: planDate(result['startDate']),
      endDate: planDate(result['endDate']),
      uncertain: result['uncertain'] == true,
    );
  }
}
