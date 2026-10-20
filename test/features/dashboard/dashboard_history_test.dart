import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/dashboard/repositories/dashboard_repository.dart';

void main() {
  test('a sample date has the same calories in daily and weekly summaries',
      () async {
    const repository = SampleDashboardRepository();
    //offline sampling not directly connected for firebase for testing
    for (final end in [DateTime(2026, 3, 1), DateTime(2027, 1, 1)]) {
      final summary = await repository.load(end);
      final next =
          await repository.load(DateTime(end.year, end.month, end.day + 1));
      for (final day in summary.week) {
        final daily = await repository.load(day.date);
        expect(day.calories, daily.energy.amount,
            reason: 'Daily total for ${day.date}');
        final overlap = next.week.where((item) => item.date == day.date);
        if (overlap.isNotEmpty) {
          expect(overlap.single.calories, day.calories,
              reason: 'Changing the selected day must not change its history');
        }
        //the existing tests checked date boundaries and meal totals,
        //but didn’t check agreement between daily and weekly calories.
      }
    }
  });
}
