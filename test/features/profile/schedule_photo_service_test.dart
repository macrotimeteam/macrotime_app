import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/profile/data/schedule_photo_service.dart';

void main() {
  test('reads grouped classes and keeps the printed end date separate', () {
    final result = parseSchedulePhotoLines([
      'CPSC 471 Computer Communications',
      'Mon, Wed | 8:30 AM – 9:45 AM',
      'CPSC 462 Software Design | MW | 10:00 AM – 11:15 AM',
      'MUS 355 Film Music | Mon Wed | 11:30–12:45 PM',
      'Last day Dec 18, 2026',
    ]);
    expect(result.entries.map((entry) => (entry.start, entry.end)),
        [(510, 585), (600, 675), (690, 765)]);
    expect(result.entries.every((entry) => entry.weekdays.containsAll({1, 3})),
        isTrue);
    expect(result.entries.first.label, 'CPSC 471 Computer Communications');
    expect(result.endDate, DateTime(2026, 12, 18));
  });

  test('reads weekday ranges and a dated overnight shift', () {
    final result = parseSchedulePhotoLines([
      'Mon–Fri | 09:00–17:00',
      '2026-12-20 | 9:00 PM–2:00 AM',
    ]);
    expect(result.endDate, isNull);
    expect(result.entries.first.weekdays, {1, 2, 3, 4, 5});
    expect(result.entries.last.date, DateTime(2026, 12, 20));
    expect(result.entries.last.weekdays, isEmpty);
    expect(result.entries.last.end, 120);
  });

  test('leaves unreadable and conflicting entries for review', () {
    final result = parseSchedulePhotoLines([
      '9–5',
      'End date Dec 18, 2026',
      'End date Dec 20, 2026',
    ]);
    expect(result.entries, isEmpty);
    expect(result.uncertain, isTrue);
    expect(result.endDate, isNull);
  });
}
